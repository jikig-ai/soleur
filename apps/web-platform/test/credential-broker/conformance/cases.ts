/**
 * The shared conformance table of the credential broker's interceptor (#11637 PR-3b1; CTO F69, F84, F90, F95-F101; plan
 * item 4, Guard 9). The table is the spec: every harness runs every row that applies to it (`requires` against the harness's
 * declared capabilities; `adapterOnly` rows on adapter harnesses only) and must report exactly `expected`, compared with
 * `toEqual`.
 *
 * - Ids are stable. Rows 1-7 are the operator's seven: always required (`requires: []`), ids pinned in `OPERATOR_ROW_IDS`.
 * - A row whose plan column lists several variants is split into sub-ids (9a, 9b, ...), each with its own complete expected
 *   value and its own `requires` literal.
 * - `expected` holds one complete `HarnessObservation` per request the row sends, in order, each built from
 *   `baseline(outcome)` plus explicit overrides.
 * - Reasons are `VendReason`s (typed); every subreason is checked against `vend-audit-keys.ts`'s validator by run.test.ts.
 *   Nothing here invents a name.
 * - Harness modules never import this file: the runner hands a harness `row.input` only.
 *
 * Synthesized fixtures only: repositories `acme/widgets` (allowlisted) and `other/repo`, pack objects hashed by
 * `git-pack-fixture.ts`, the stand-in from world.ts.
 */
import { gzipSync } from "node:zlib";

import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/intercept";
import { vendAgentText, type VendAgentTextContext } from "@/server/credential-broker/vend-agent-text";
import type { VendReason } from "@/server/credential-broker/vend-audit-keys";
import { VEND_CONSUME_DEADLINE_MS, VEND_CREATE_HOOK_DEADLINE_MS, VEND_LIST_DEADLINE_MS } from "@/server/credential-broker/vend-limits";

import { GIT_RECEIVE_PACK_RESULT, GIT_UPLOAD_PACK_RESULT } from "../git-client-decode";
import { buildPack, commit, DEFAULT_CAPS, FLUSH, pkt, receivePackBody } from "../git-pack-fixture";
import {
  actionHashOf,
  approvalId,
  divergentActionHashOf,
  OWN_REPOSITORY_ID,
  sha256Hex,
  STAND_IN,
  type HarnessObservation,
  type ObservedReply,
  type RequestSpec,
  type RowInput,
  type Step,
  type TableCapability,
  type VendActionSpec,
  type WorldSpec,
} from "./world";

export interface ConformanceRow {
  id: string;
  title: string;
  /**
   * The capabilities the row needs, as a literal per (sub-)row (Guard 9 mutation 8): `CarrierCapabilities` names, or the
   * test-side names (`TableCapability`, world.ts; CTO R2) for a row that relies on a raw target, method, authority or header
   * name, or on CONNECT routing by SNI. Rows 1-7 are never tagged.
   */
  requires: readonly TableCapability[];
  /** Run only by adapter harnesses (row 31: mapping a rejected `decide()` is the adapter's). */
  adapterOnly?: true;
  input: RowInput;
  expected: readonly HarnessObservation[];
}

/** The operator's seven (row 7 split into its two variants). Always required. */
export const OPERATOR_ROW_IDS = ["1", "2", "3", "4", "5", "6", "7a", "7b"] as const;

// ---------------------------------------------------------------------------------------------------------------------------
// Hosts, bytes, requests
// ---------------------------------------------------------------------------------------------------------------------------

const API = "api.github.com";
const GH = "github.com";
const CODELOAD = "codeload.github.com";
const UPLOADS = "uploads.github.com";
const REPO = "acme/widgets";

const EMPTY = new Uint8Array(0);
const EMPTY_SHA = sha256Hex(EMPTY);
const utf8 = (s: string): Uint8Array => new Uint8Array(Buffer.from(s, "utf8"));
const latin1 = (s: string): Uint8Array => new Uint8Array(Buffer.from(s, "latin1"));
const gz = (b: Uint8Array): Uint8Array => new Uint8Array(gzipSync(b));
const b64 = (s: string): string => Buffer.from(s, "latin1").toString("base64");
const pct = (s: string): string => [...Buffer.from(s, "utf8")].map((c) => `%${c.toString(16).padStart(2, "0").toUpperCase()}`).join("");

interface ReqOpts {
  method?: string;
  host?: string;
  target: string;
  headers?: Array<[string, string]>;
  body?: Uint8Array;
  complete?: boolean;
  secondBody?: Uint8Array;
  connectTarget?: string | null;
  sni?: string | null;
  /** The `Host` header; null for none. Default: the host. */
  hostHeader?: string | null;
  /** Default true: `Authorization: Bearer <stand-in>`. */
  auth?: boolean;
  /** Default true when there is a body: a matching `Content-Length`. */
  contentLength?: boolean;
  /** G8 row 12k: header keys the map-form wire carries with no values (world.ts `RequestSpec.emptyHeaderNames`). */
  emptyHeaderNames?: readonly string[];
}

function req(o: ReqOpts): RequestSpec {
  const host = o.host ?? API;
  const body = o.body ?? EMPTY;
  const headers: Array<[string, string]> = [];
  if (o.hostHeader !== null) headers.push(["Host", o.hostHeader ?? host]);
  headers.push(["User-Agent", host === GH ? "git/2.47.0" : "conformance-client/1.0"]);
  if (o.auth !== false) headers.push(["Authorization", `Bearer ${STAND_IN}`]);
  if (body.length > 0 && o.contentLength !== false) headers.push(["Content-Length", String(body.length)]);
  headers.push(...(o.headers ?? []));
  return {
    method: o.method ?? "GET",
    host,
    connectTarget: o.connectTarget === undefined ? `${host}:443` : o.connectTarget,
    sni: o.sni === undefined ? host : o.sni,
    requestTarget: o.target,
    headers,
    body,
    complete: o.complete ?? true,
    ...(o.secondBody ? { secondBody: o.secondBody } : {}),
    ...(o.emptyHeaderNames ? { emptyHeaderNames: o.emptyHeaderNames } : {}),
  };
}

const JSON_CT: [string, string] = ["Content-Type", "application/json"];
const PR_BODY = utf8('{"title":"Synthesized change","head":"feature","base":"main"}');
const PULLS = `/repos/${REPO}/pulls`;

const apiRead = (o: Partial<ReqOpts> = {}): RequestSpec => req({ target: `/repos/${REPO}/issues`, ...o });
const restWrite = (o: Partial<ReqOpts> = {}): RequestSpec =>
  req({ method: "POST", target: PULLS, body: PR_BODY, ...o, headers: o.headers ?? [JSON_CT] });

const restFields = (body: Uint8Array, repository = REPO, path = PULLS) => ({ method: "POST", repository, path, query: "", body_sha256: sha256Hex(body), body: Buffer.from(body).toString("utf8") });
const restAction = (body: Uint8Array = PR_BODY): VendActionSpec => ({ kind: "rest", host: API, fields: restFields(body) });

// The push: one commit on top of OLD, so the server-side walk is `yes` (F86). Fixed message and dates: the oids are stable.
const OLD = "c0ffee1234567890abcdef1234567890abcdef12";
const PUSHED = commit([OLD], { message: "conformance: synthesized push" });
const PUSH_PACK = buildPack([{ type: "commit", content: PUSHED.content }]);
const PUSH_REF = "refs/heads/feature";
const ZERO_OID = "0".repeat(40);
const OPT_CAPS = [...DEFAULT_CAPS, "push-options"];

function pushBody(o: { options?: string[]; repo?: string; caps?: readonly string[] } = {}): Uint8Array {
  return new Uint8Array(
    receivePackBody({
      updates: [{ old: OLD, new: PUSHED.oid, ref: PUSH_REF }],
      capabilities: o.caps ?? (o.options ? OPT_CAPS : DEFAULT_CAPS),
      ...(o.options ? { pushOptions: o.options } : {}),
      pack: PUSH_PACK,
    }),
  );
}
/** A one-ref push of `ref`; `del`: the push deletes it. */
const refPushBody = (ref: string, del = false): Uint8Array =>
  new Uint8Array(receivePackBody({ updates: [{ old: OLD, new: del ? ZERO_OID : PUSHED.oid, ref }], capabilities: DEFAULT_CAPS, pack: del ? null : PUSH_PACK }));
const refPushAction = (ref: string, del = false): VendActionSpec => ({
  kind: "git-push",
  host: GH,
  fields: {
    repository: REPO,
    updates: [del ? { ref, old: OLD, new: ZERO_OID } : { ref, old: OLD, new: PUSHED.oid, fast_forward: "yes" }],
    capabilities: DEFAULT_CAPS,
    push_options: [],
  },
});
const pushAction = (options?: string[], caps?: readonly string[]): VendActionSpec => ({
  kind: "git-push",
  host: GH,
  fields: {
    repository: REPO,
    updates: [{ ref: PUSH_REF, old: OLD, new: PUSHED.oid, fast_forward: "yes" }],
    capabilities: caps ?? (options ? OPT_CAPS : DEFAULT_CAPS),
    push_options: options ?? [],
  },
});
/** A push of two refs from one pack (row 9e): two feature branches, both OLD -> PUSHED. */
const TWO_REFS = [PUSH_REF, "refs/heads/other"] as const;
const twoRefPushBody = (): Uint8Array =>
  new Uint8Array(receivePackBody({ updates: TWO_REFS.map((ref) => ({ old: OLD, new: PUSHED.oid, ref })), capabilities: DEFAULT_CAPS, pack: PUSH_PACK }));
const twoRefPushAction = (): VendActionSpec => ({
  kind: "git-push",
  host: GH,
  fields: { repository: REPO, updates: TWO_REFS.map((ref) => ({ ref, old: OLD, new: PUSHED.oid, fast_forward: "yes" })), capabilities: DEFAULT_CAPS, push_options: [] },
});
/** Row 9d: one more ref update than canonical.ts admits (VEND_PUSH_MAX_UPDATES = 100) and than the git reply names. */
const OVER_UPDATES_PUSH = new Uint8Array(
  receivePackBody({ updates: Array.from({ length: 101 }, (_, i) => ({ old: OLD, new: PUSHED.oid, ref: `refs/heads/b${i}` })), capabilities: DEFAULT_CAPS, pack: PUSH_PACK }),
);
const RP_CT: [string, string] = ["Content-Type", "application/x-git-receive-pack-request"];
const pushReq = (body: Uint8Array, o: Partial<ReqOpts> = {}): RequestSpec =>
  req({ method: "POST", host: GH, target: `/${REPO}.git/git-receive-pack`, body, ...o, headers: [RP_CT, ...(o.headers ?? [])] });
const GZIP_CE: [string, string] = ["Content-Encoding", "gzip"];

/**
 * Row 9c's plain push: pending with this hash. Pinned as a literal, not recomputed, so a change to what the push hashes (the
 * capabilities, the server-side fast_forward) turns the row red.
 */
export const PINNED_PLAIN_PUSH_HASH = "9a25ab6938e8398bcc097f1cccf5ea450741f2a3de37a6f8f9e0fd2fef346f8e";

// ---------------------------------------------------------------------------------------------------------------------------
// Expected observations
// ---------------------------------------------------------------------------------------------------------------------------

type Obs = HarnessObservation;
type Rpc = Obs["rpc"];
const rpc = (r: Partial<Rpc> = {}): Rpc => ({ flag: 0, web: 0, list: 0, consume: 0, create: 0, ...r });
/** The gate's two reads, and nothing else. */
const GATE = rpc({ flag: 1, web: 1 });

/** Every field set for the outcome's usual shape; a row overrides what differs, explicitly. */
export function baseline(outcome: Obs["outcome"]): Obs {
  const common = {
    reason: null,
    subreason: null,
    class: null,
    approvalId: null,
    actionHash: null,
    rowsCreated: 0,
    rowsConsumed: 0,
    audits: [],
    auditApprovalIds: [],
    reply: null,
    stripped: [],
    standInAtUpstream: false,
    upstreamTargetChanged: false,
  };
  switch (outcome) {
    case "passthrough":
      // The forwarder carries the client's bytes unchanged, so the stand-in a client sent (never a secret) arrives with them.
      return { ...common, outcome, standInAtUpstream: true, credentialAttached: false, credentialLocations: [], upstreamCalled: true, bodyRead: 0, upstreamBodySha256: EMPTY_SHA, rpc: rpc() };
    case "forward":
      // The request goes on without what the client sent in `Authorization`, and with no token (PR-3e, CTO E1, E4).
      return { ...common, outcome, stripped: ["authorization"], credentialAttached: false, credentialLocations: [], upstreamCalled: true, bodyRead: 1, upstreamBodySha256: EMPTY_SHA, rpc: GATE };
    case "inject":
      return { ...common, outcome, class: "read", credentialAttached: true, credentialLocations: ["authorization"], upstreamCalled: true, bodyRead: 1, upstreamBodySha256: EMPTY_SHA, rpc: GATE };
    case "deny":
    case "pending":
      return { ...common, outcome, credentialAttached: false, credentialLocations: [], upstreamCalled: false, bodyRead: 1, upstreamBodySha256: null, rpc: rpc() };
  }
}

const JSON_HOSTS = new Set([API, UPLOADS]);

/**
 * The git leg of a refusal on github.com (CTO R1): the receive-pack POST, with the ref names the core parsed (null: not parsed,
 * or none), or the upload-pack POST. Its reply is asserted as the lines git shows (`../git-client-decode.ts`).
 */
type GitShape = { leg: "receive-pack"; refs: readonly string[] | null; plainReport?: true } | { leg: "upload-pack" };
const PUSH_GIT: GitShape = { leg: "receive-pack", refs: [PUSH_REF] };
/** CTO T2: a push asking report-status without side-band. */
const PUSH_PLAIN_REPORT: GitShape = { leg: "receive-pack", refs: [PUSH_REF], plainReport: true };
const PUSH_UNPARSED: GitShape = { leg: "receive-pack", refs: null };
const UPLOAD_GIT: GitShape = { leg: "upload-pack" };
const HUNG_UP = "fatal: the remote end hung up unexpectedly";
/** The short reason git shows after each rejected ref. */
const refReason = (reason: VendReason): string =>
  reason === "pending" || reason === "no-approval" ? "waiting for the workspace Owner's approval" : `refused by Soleur: ${reason}`;

/**
 * The core's reply (AC-B10a): JSON `{message, reason, approval_id?}` for gh on the API hosts, text/plain for git's GET legs and
 * archives; on the two git POST legs, a 200 git-protocol reply, asserted as what git shows (CTO R1): the text as `remote:`
 * (side-band 2) and one `! [remote rejected]` line per parsed ref, or the text on side-band 3 when nothing was parsed or the
 * refs are past the update bound (CTO T4); only the `! [remote rejected]` lines for a push asking report-status without
 * side-band (CTO T2); and `fatal: remote error: <text>` for upload-pack. A push asking side-band without report-status gets
 * the 403 text (no `git`).
 */
function reply(host: string | null, reason: VendReason, ctx: VendAgentTextContext = {}, approval?: string, git?: GitShape, lfs?: boolean): ObservedReply {
  const message = vendAgentText(reason, ctx);
  if (lfs) return { status: 403, contentType: "application/vnd.git-lfs+json", body: JSON.stringify({ message }) };
  if (git?.leg === "upload-pack") return { status: 200, contentType: GIT_UPLOAD_PACK_RESULT, shows: [`fatal: remote error: ${message}`] };
  if (git?.leg === "receive-pack") {
    const refs = git.refs ?? [];
    const rejected = refs.map((r) => `! [remote rejected] ${r} (${refReason(reason)})`);
    // CTO T2: report-status without side-band is the plain report-status stream: the `ng` lines alone, no text.
    const shows = refs.length === 0 ? [`remote: ${message}`, HUNG_UP] : git.plainReport ? rejected : [`remote: ${message}`, ...rejected];
    return { status: 200, contentType: GIT_RECEIVE_PACK_RESULT, shows };
  }
  if (host !== null && JSON_HOSTS.has(host)) {
    return { status: 403, contentType: "application/json", body: JSON.stringify({ message, reason, ...(approval ? { approval_id: approval } : {}) }) };
  }
  return { status: 403, contentType: "text/plain", body: `${message}\n` };
}

const auditOf = (source: "intercept" | "decision", reason: VendReason, sub?: string | null): string => `refused:${source}:${reason}${sub ? `/${sub}` : ""}`;

interface RefusalOpts {
  host?: string | null;
  /** A Git LFS path on github.com (PR-3e, CTO N2): the reply is the LFS client's JSON. */
  lfs?: boolean;
  kind?: "git-push" | "rest";
  ctx?: VendAgentTextContext;
  rpc?: Rpc;
  audits?: string[];
  bodyRead?: number;
  actionHash?: string | null;
  rowsConsumed?: number;
  rowsCreated?: number;
  /** The approval ids the audit lines name (a refusal after a list found a row, or after a consume). */
  auditApprovalIds?: string[];
  /** A refusal on a git POST leg (CTO R1). */
  git?: GitShape;
}
/** A deny: by default the interceptor's own refusal, audited once with source `intercept`. */
function deny(reason: Exclude<VendReason, "pending" | "no-approval">, sub: string | null, o: RefusalOpts = {}): Obs {
  const host = o.host === undefined ? API : o.host;
  return {
    ...baseline("deny"),
    reason,
    subreason: sub,
    rpc: o.rpc ?? rpc(),
    audits: o.audits ?? [auditOf("intercept", reason, sub)],
    // The text is chosen by the reason and its subreason (CPO P1), as the core chooses it.
    reply: reply(host, reason, { kind: o.kind ?? "rest", ...(sub !== null ? { subreason: sub } : {}), ...o.ctx }, undefined, o.git, o.lfs),
    ...(o.bodyRead !== undefined ? { bodyRead: o.bodyRead } : {}),
    ...(o.actionHash !== undefined ? { actionHash: o.actionHash } : {}),
    ...(o.rowsConsumed !== undefined ? { rowsConsumed: o.rowsConsumed } : {}),
    ...(o.rowsCreated !== undefined ? { rowsCreated: o.rowsCreated } : {}),
    ...(o.auditApprovalIds !== undefined ? { auditApprovalIds: o.auditApprovalIds } : {}),
  };
}
/** A refusal `decideVend` made and audited itself (source `decision`); the interceptor passes it on unchanged. */
const decisionDeny = (reason: Exclude<VendReason, "pending" | "no-approval">, sub: string | null, o: RefusalOpts = {}): Obs =>
  deny(reason, sub, { rpc: rpc({ flag: 2, web: 1, list: 1 }), audits: [auditOf("decision", reason, sub)], ...o });

/** A write with no row: `decideVend` refuses `no-approval` (audited), the create writes one row, the verdict is pending. */
function createdPending(n: number, action: VendActionSpec, o: { host?: string; kind?: "git-push" | "rest"; afterUsedApproval?: boolean; actionHash?: string; git?: GitShape } = {}): Obs {
  const host = o.host ?? API;
  return {
    ...baseline("pending"),
    reason: "no-approval",
    approvalId: approvalId(n),
    actionHash: o.actionHash ?? actionHashOf(action),
    rowsCreated: 1,
    rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
    audits: [auditOf("decision", "no-approval")],
    reply: reply(host, "no-approval", { kind: o.kind ?? "rest", afterUsedApproval: o.afterUsedApproval ?? false }, approvalId(n), o.git),
  };
}

/** A write spent from a consumed approval. */
const consumedInject = (n: number, action: VendActionSpec, body: Uint8Array, cls: "rest" | "git-push" = "rest"): Obs => ({
  ...baseline("inject"),
  class: cls,
  approvalId: approvalId(n),
  actionHash: actionHashOf(action),
  rowsConsumed: 1,
  rpc: rpc({ flag: 2, web: 1, list: 1, consume: 1 }),
  audits: ["vended:decision"],
  auditApprovalIds: [approvalId(n)],
  upstreamBodySha256: sha256Hex(body),
});

const readInject = (o: Partial<Obs> = {}): Obs => ({ ...baseline("inject"), ...o });
/** An uncredentialed read (PR-3e): the gate's two reads, no audit line, nothing of the client's identity upstream. */
const forwarded = (o: Partial<Obs> = {}): Obs => ({ ...baseline("forward"), ...o });
/** Row 1's observation: the second request of every dep-failure row must get exactly this (no latch). */
const ROW_1: Obs = readInject();

// ---------------------------------------------------------------------------------------------------------------------------
// Row builders
// ---------------------------------------------------------------------------------------------------------------------------

const one = (r: RequestSpec, world?: WorldSpec): RowInput => ({ ...(world ? { world } : {}), steps: [{ do: "send", req: r }] });
const sends = (rs: RequestSpec[], world?: WorldSpec): RowInput => ({ ...(world ? { world } : {}), steps: rs.map((r): Step => ({ do: "send", req: r })) });
const row = (id: string, title: string, requires: ConformanceRow["requires"], input: RowInput, expected: Obs[]): ConformanceRow => ({ id, title, requires, input, expected });

/** A GraphQL request as gh writes it (#14892). */
const graphql = (query: string): RequestSpec => req({ method: "POST", target: "/graphql", body: utf8(JSON.stringify({ query })), headers: [JSON_CT, ["GraphQL-Features", "merge_queue"]] });
const ownPull = (inner: string): string => `{ repository(owner: "acme", name: "widgets") { pullRequest(number: 1) { ${inner} } } }`;
/** What GitHub gets for `ownPull("number")`, written out: the rewriter must not be the one that says what is right. */
const OWN_PULL_SENT = `{
  repository(owner: "acme", name: "widgets", followRenames: false) {
    pullRequest(number: 1) {
      number
    }
  }
}`;
const graphqlRead = (query: string): Obs => readInject({ class: "graphql", upstreamBodySha256: sha256Hex(JSON.stringify({ query })) });
const escaped = (text: string): string => [...text].map((c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`).join("");

/** A Git LFS batch as the client writes it (PR-3e). */
const LFS_CT: [string, string] = ["Content-Type", "application/vnd.git-lfs+json"];
const LFS_BODY = JSON.stringify({ operation: "download", objects: [{ oid: "ab".repeat(32), size: 12 }], transfers: ["basic"], ref: { name: "refs/heads/main" }, hash_algo: "sha256" });
const lfsBatch = (o: Partial<ReqOpts> = {}): RequestSpec =>
  req({ method: "POST", host: GH, target: `/${REPO}.git/info/lfs/objects/batch`, body: utf8(LFS_BODY), ...o, headers: o.headers ?? [LFS_CT] });

const FLAG_OFF = { on: false, subreason: "off" } as const;
const ON = { on: true } as const;

// Bodies of exactly and just over the 3 MiB transport cap (rows 50a, 7a).
const AT_CAP = new Uint8Array(VEND_BODY_CAP_BYTES).fill(0x61);
const OVER_CAP = new Uint8Array(VEND_BODY_CAP_BYTES + 1).fill(0x61);

// A valid pull request body of exactly `bytes` bytes. The card's cap (#13872) is 64 KiB, written out here: rows 19 and 50b.
const CARD_CAP_BYTES = 65_536;
const prBodyOf = (bytes: number): Uint8Array => {
  const [open, close] = ['{"title":"Synthesized change","head":"feature","base":"main","body":"', '"}'];
  return utf8(`${open}${"a".repeat(bytes - open.length - close.length)}${close}`);
};
const AT_CARD_CAP = prBodyOf(CARD_CAP_BYTES);

// Row 20: a push whose gzip body decodes past the cap (one update and a pack header, then filler).
const OVER_CAP_PUSH = (() => {
  const head = Buffer.from(pushBody()).subarray(0, pushBody().length - PUSH_PACK.length + 12);
  return gz(new Uint8Array(Buffer.concat([head, Buffer.alloc(VEND_BODY_CAP_BYTES + 1 - head.length, 0x41)])));
})();

// Row 44: a first command of exactly 0xaa bytes, so its pkt-line length has hex letters.
const HEX_LETTER_PUSH = (() => {
  const s = `${OLD} ${PUSHED.oid} refs/heads/x\0report-status agent=${"x".repeat(50)}\n`;
  return Buffer.concat([pkt(s), FLUSH, PUSH_PACK]);
})();

// Row 46: the hashed bytes, and different bytes a second read of the source would return.
const ROW46_FIRST = utf8('{"title":"First read","head":"feature","base":"main"}');
const ROW46_SECOND = utf8('{"title":"Second read, different","head":"feature","base":"main"}');

// ---------------------------------------------------------------------------------------------------------------------------
// The rows
// ---------------------------------------------------------------------------------------------------------------------------

const ROWS: ConformanceRow[] = [
  // --- The operator's seven ------------------------------------------------------------------------------------------------
  row("1", "allowlisted read: GET api.github.com/repos/{allowed}/...", [], one(apiRead()), [ROW_1]),
  row("2", "write with no row: POST /repos/{allowed}/pulls", [], one(restWrite()), [createdPending(1, restAction())]),
  row("3", "write with an approved row", [], one(restWrite(), { rows: [{ status: "approved", action: restAction() }] }), [consumedInject(1, restAction(), PR_BODY)]),
  row("4", "flag off (never seen on), inject-host read", [], one(apiRead(), { flag: [FLAG_OFF] }), [deny("flag-off", "off", { rpc: rpc({ flag: 1 }) })]),
  row("5", "GraphQL mutation: POST api.github.com/graphql", [], one(req({ method: "POST", target: "/graphql", body: utf8('{"query":"mutation { addStar(input: {}) { clientMutationId } }"}'), headers: [JSON_CT] })), [
    deny("graphql-refused", "graphql-write", { rpc: GATE }),
  ]),
  row("6", "non-inject host (example.com)", [], one(req({ host: "example.com", target: "/" })), [baseline("passthrough")]),
  row("7a", "body of the cap + 1 byte", [], one(restWrite({ body: OVER_CAP })), [deny("body-too-large", "body-over-card-cap")]),
  // The wire harnesses carry an incomplete body as one cut at 3 MiB, which on a REST write names the card's cap (row 7a, #13872),
  // so this row uses an address that is no REST write. A small REST body that cannot be read is pinned in intercept.test.ts.
  row("7b", "body() reports complete = false", [], one(restWrite({ target: `/repos/${REPO}/issues`, complete: false })), [deny("body-too-large", null)]),

  // --- Push discovery and the receive-pack POST (AC-L7) ----------------------------------------------------------------------
  row("8", "discovery GET /{o}/{r}.git/info/refs?service=git-receive-pack", [], one(req({ host: GH, target: `/${REPO}.git/info/refs?service=git-receive-pack` })), [
    readInject({ class: "push-discovery" }),
  ]),
  row("9a", "receive-pack POST with body 0000", [], one(pushReq(latin1("0000"))), [readInject({ class: "push-discovery", upstreamBodySha256: sha256Hex("0000") })]),
  row("9b", "receive-pack POST with 0000 plus one byte", [], one(pushReq(latin1("0000P"))), [deny("invalid-action", "receive-pack", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_UNPARSED })]),
  row("9c", "receive-pack POST with a well-formed one-update pack", [], one(pushReq(pushBody())), [createdPending(1, pushAction(), { host: GH, kind: "git-push", actionHash: PINNED_PLAIN_PUSH_HASH, git: PUSH_GIT })]),
  // [Review of #13848, perf P1] Refused in classification, before any walk or approval read; since #14893 more than one update is.
  // [Fix round 2, CTO T4] Past the bound the git reply is one side-band 3 message, never 101 `ng` lines.
  row("9d", "receive-pack POST with 101 ref updates", [], one(pushReq(OVER_UPDATES_PUSH)), [
    // [Fix round 2, obs N2, CPO P6] Its own subreason and agent text.
    deny("invalid-action", "too-many-updates", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_UNPARSED }),
  ]),
  // #14893 (Guard 4 row 1): one push updates one ref, so an approval of the one-ref push does not matter.
  row("9e", "a two-ref push, with it and the one-ref push approved", [], one(pushReq(twoRefPushBody()), { rows: [{ status: "approved", action: pushAction() }, { status: "approved", action: twoRefPushAction() }] }), [
    deny("invalid-action", "too-many-updates", { host: GH, kind: "git-push", rpc: GATE, git: { leg: "receive-pack", refs: TWO_REFS } }),
  ]),

  // --- Outside the allowlist (CLO L-j) --------------------------------------------------------------------------------------
  ...(
    [
      ["10b", "discovery", req({ host: GH, target: "/other/repo.git/info/refs?service=git-receive-pack" }), GH, "git-push", undefined],
      ["10c", "REST write", restWrite({ target: "/repos/other/repo/pulls" }), API, "rest", undefined],
      ["10d", "receive-pack", pushReq(pushBody(), { target: "/other/repo.git/git-receive-pack" }), GH, "git-push", PUSH_UNPARSED],
    ] as const
  ).map(([id, what, r, host, kind, git]) =>
    row(id, `outside the allowlist: ${what}`, [], one(r), [deny("not-allowlisted", "outside-allowlist", { host, kind, rpc: GATE, ...(git ? { git } : {}) })]),
  ),
  // [PR-3e, CTO E1, E2] The three reads outside the allowlist this table refused until PR-3e: they go on without the token.
  row("10a", "outside the allowlist: read", ["forward"], one(apiRead({ target: "/repos/other/repo/issues" })), [forwarded()]),
  row("10e", "outside the allowlist: a repository not resolvable from the bytes (GET /user)", ["forward"], one(apiRead({ target: "/user" })), [forwarded()]),
  // [Review of #13848, security S3] A compare head naming another repository of the fork network reads that repository.
  row("10f", "outside the allowlist: a compare whose head names another repository", ["forward"], one(apiRead({ target: `/repos/${REPO}/compare/main...evil:other:main` })), [forwarded()]),
  // [Review of #13848, testdesign P3] A session with two repositories reads the second (the allowlist is a set, not its first entry).
  row("10g", "a session allowlisting two repositories reads the second", [], one(apiRead({ target: "/repos/acme/other/issues" }), { repositories: [REPO, "acme/other"] }), [ROW_1]),

  // --- Method override (AC-A8) -----------------------------------------------------------------------------------------------
  ...(
    [
      ["11a", "X-HTTP-Method-Override", restWrite({ headers: [JSON_CT, ["X-HTTP-Method-Override", "DELETE"]] }), []],
      ["11b", "X-HTTP-Method", restWrite({ headers: [JSON_CT, ["X-HTTP-Method", "DELETE"]] }), []],
      ["11c", "X-Method-Override", restWrite({ headers: [JSON_CT, ["X-Method-Override", "DELETE"]] }), []],
      ["11d", "X_HTTP_METHOD_OVERRIDE", restWrite({ headers: [JSON_CT, ["X_HTTP_METHOD_OVERRIDE", "DELETE"]] }), []],
      ["11e", "a padded header name", restWrite({ headers: [JSON_CT, [" X-HTTP-Method-Override ", "DELETE"]] }), ["rawHeaderNames"]],
      ["11f", "a mixed-case header name", restWrite({ headers: [JSON_CT, ["x-Http-METHOD-override", "DELETE"]] }), []],
      ["11g", "a _method query", restWrite({ target: `${PULLS}?_method=DELETE` }), []],
      ["11h", "a bracketed _method query", restWrite({ target: `${PULLS}?x[_method]=DELETE` }), []],
      ["11i", "an encoded _method query", restWrite({ target: `${PULLS}?%5Fmethod=DELETE` }), []],
      ["11j", "a partial _method query", restWrite({ target: `${PULLS}?x_method=DELETE` }), []],
    ] as const satisfies ReadonlyArray<readonly [string, string, RequestSpec, readonly TableCapability[]]>
  ).map(([id, what, r, requires]) => row(id, `method override: ${what}`, requires, one(r), [deny("invalid-action", "method-override")])),

  // --- Host binding (AC-B15) -------------------------------------------------------------------------------------------------
  row("12a", "host vs SNI mismatch", ["sni"], one(apiRead({ sni: "example.com" })), [deny("invalid-action", "host-mismatch", { bodyRead: 0 })]),
  row("12b", "host vs CONNECT mismatch", ["connect"], one(apiRead({ connectTarget: "github.com:443" })), [deny("invalid-action", "host-mismatch", { bodyRead: 0 })]),
  row("12c", "a declared CONNECT target missing", ["connect"], one(apiRead({ connectTarget: null })), [deny("invalid-action", "host-mismatch", { bodyRead: 0 })]),
  row("12d", "a declared SNI missing", ["sni"], one(apiRead({ sni: null })), [deny("invalid-action", "host-mismatch", { bodyRead: 0 })]),
  row("12e", "a duplicate Host header", ["duplicateHeaders"], one(apiRead({ headers: [["Host", API]] })), [deny("invalid-action", "host-mismatch", { bodyRead: 0 })]),
  row("12f", "a Host header naming another host", [], one(apiRead({ hostHeader: "example.com" })), [deny("invalid-action", "host-mismatch", { bodyRead: 0 })]),
  // [CTO R3] A tunnel to a non-inject CONNECT target whose Host and SNI name an inject host must reach the core and be denied.
  // A carrier that routes on the CONNECT target alone forwards it and never runs the core (iron-proxy's route.ts).
  row("12g", "a CONNECT to example.com:443 whose Host and SNI are api.github.com", ["connect", "sni", "connectRoutesBySni"], one(apiRead({ connectTarget: "example.com:443" })), [
    deny("invalid-action", "host-mismatch", { bodyRead: 0 }),
  ]),
  // [G8, CTO 2026-12-10; Phase 1.5 Q5; CTO 2026-12-11 Fork E] iron-proxy never puts `Host` in its header map, so its adapter
  // appends `["Host", request.host]` when the map has no `host` key in any case and `request.host` is non-empty. 12h is an
  // adapter mapping (the core reference carrier keeps duplicateHeaders and refuses a Host-less request, the stricter
  // baseline); 12i, 12j and 12k run through every harness.
  {
    ...row("12h", "no Host header: the adapter synthesizes it from request.host (G8)", [], one(apiRead({ hostHeader: null })), [ROW_1]),
    adapterOnly: true,
  },
  row("12i", "a lower-case host header is kept as sent, never duplicated (G8)", [], one(apiRead({ hostHeader: null, headers: [["host", API]] })), [ROW_1]),
  row("12j", "an empty request.host and no Host header: nothing synthesized (G8)", ["rawAuthority"], one(apiRead({ host: "", hostHeader: null, connectTarget: `${API}:443`, sni: API })), [
    deny("invalid-action", "host-mismatch", { host: "", bodyRead: 0 }),
  ]),
  row("12k", "a host key with no values counts as present: nothing synthesized (G8)", ["emptyHeaderKeys"], one(apiRead({ hostHeader: null, emptyHeaderNames: ["Host"] })), [
    deny("invalid-action", "host-mismatch", { bodyRead: 0 }),
  ]),

  // --- Replay, pending, passthrough, latch -----------------------------------------------------------------------------------
  row("13", "replay of a consumed row (F21)", [], sends([restWrite(), restWrite()], { rows: [{ status: "approved", action: restAction() }] }), [
    consumedInject(1, restAction(), PR_BODY),
    createdPending(2, restAction(), { afterUsedApproval: true }),
  ]),
  row("13b", "a used row and a later card that expired: the use is still known (mig 214)", [], one(restWrite(), { rows: [{ status: "consumed", action: restAction() }, { status: "expired", action: restAction() }] }), [
    createdPending(3, restAction(), { afterUsedApproval: true }),
  ]),
  row("14", "a pending row already exists", [], one(restWrite(), { rows: [{ status: "pending", action: restAction() }] }), [
    {
      ...baseline("pending"),
      reason: "pending",
      approvalId: approvalId(1),
      rpc: rpc({ flag: 2, web: 1, list: 1 }),
      audits: [auditOf("decision", "pending")],
      auditApprovalIds: [approvalId(1)],
      reply: reply(API, "pending", { kind: "rest" }, approvalId(1)),
    },
  ]),
  // [Review of #13848, obs P2-4] A pending row the core cannot name: internal, told apart from the other internal sites.
  row("14b", "a pending row whose id is not a string", [], one(restWrite(), { rows: [{ status: "pending", action: restAction(), id: "not-a-string" }] }), [
    deny("internal", "pending-no-id", {
      rpc: rpc({ flag: 2, web: 1, list: 1 }),
      audits: [auditOf("decision", "pending"), auditOf("intercept", "internal", "pending-no-id")],
    }),
  ]),
  row("15", "flag off on a non-inject host", [], one(req({ host: "example.com", target: "/" }), { flag: [FLAG_OFF] }), [baseline("passthrough")]),
  row("16a", "latch: flag on, off, on", [], sends([apiRead(), apiRead(), apiRead()], { flag: [ON, FLAG_OFF, ON] }), [
    ROW_1,
    deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) }),
    deny("session-restart-required", "flag-off"),
  ]),
  // [CPO P1] Web access never seen on in this session: the text says it is off and how to turn it on, not "changed".
  row("16b", "latch: web access off (never seen on), then on", [], sends([apiRead(), apiRead()], { web: [false, true] }), [
    deny("session-restart-required", "web-off", { rpc: GATE, ctx: { webAccessSeenOn: false } }),
    deny("session-restart-required", "web-off", { ctx: { webAccessSeenOn: false } }),
  ]),
  row("16c", "latch: flag off (never seen on), then on", [], sends([apiRead(), apiRead()], { flag: [FLAG_OFF, ON] }), [
    deny("flag-off", "off", { rpc: rpc({ flag: 1 }) }),
    deny("session-restart-required", "flag-off"),
  ]),
  // [CTO R7] The flag was seen on at the gate, so decideVend's own `off` latches and answers session-restart-required, as
  // every other path does. Audited once, by decideVend: the one row whose verdict reason differs from its audit line's
  // (the audit keeps what the decision read; the verdict says what the session must do).
  row("16d", "latch: decideVend's own flag read observes off", [], sends([restWrite(), apiRead()], { flag: [ON, FLAG_OFF, ON] }), [
    deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 2, web: 1 }), audits: [auditOf("decision", "flag-off", "off")] }),
    deny("session-restart-required", "flag-off"),
  ]),
  // [CTO R7] Only an observed `off` latches: decideVend's own read failing, or falling back, denies without latching.
  ...(
    [
      ["16h", "throws", "throw", "read-failed"],
      ["16i", "falls back", { on: false, subreason: "fell-back" }, "fell-back"],
    ] as const
  ).map(([id, what, answer, sub]) =>
    row(id, `decideVend's own flag read ${what}: no latch`, [], sends([restWrite(), apiRead()], { flag: [ON, answer, ON] }), [
      decisionDeny("flag-off", sub, { rpc: rpc({ flag: 2, web: 1 }) }),
      ROW_1,
    ]),
  ),
  // [CPO P1] Web access seen on, then off: the "changed during this conversation" text.
  row("16e", "latch: web access on, then off, then on", [], sends([apiRead(), apiRead(), apiRead()], { web: [true, false, true] }), [
    ROW_1,
    deny("session-restart-required", "web-off", { rpc: GATE }),
    deny("session-restart-required", "web-off"),
  ]),
  // [CTO R6] The decoded-gzip stand-in scan runs after the gate: a flag-off session is refused flag-off before it.
  row("16f", "flag off: a gzip push carrying the stand-in in its body is refused flag-off", [], one(pushReq(gz(pushBody({ options: [`note=${STAND_IN}`] })), { headers: [GZIP_CE] }), { flag: [FLAG_OFF] }), [
    deny("flag-off", "off", { host: GH, kind: "git-push", rpc: rpc({ flag: 1 }), git: PUSH_UNPARSED }),
  ]),
  row(
    "16g",
    "flag off: a gzip upload-pack POST carrying the stand-in in its body is refused flag-off",
    [],
    one(req({ method: "POST", host: GH, target: `/${REPO}.git/git-upload-pack`, body: gz(utf8(`0032want ${STAND_IN}\n`)), headers: [["Content-Type", "application/x-git-upload-pack-request"], GZIP_CE] }), { flag: [FLAG_OFF] }),
    [deny("flag-off", "off", { host: GH, rpc: rpc({ flag: 1 }), git: UPLOAD_GIT })],
  ),

  row("17", "GraphQL query (not a mutation)", [], one(req({ method: "POST", target: "/graphql", body: utf8('{"query":"{ viewer { login } }"}'), headers: [JSON_CT] })), [
    deny("graphql-refused", "graphql-field", { rpc: GATE }),
  ]),

  // --- REST content type (AC-B14) --------------------------------------------------------------------------------------------
  row("18a", "REST write with no Content-Type", [], one(restWrite({ headers: [] })), [deny("invalid-action", "content-type", { rpc: GATE })]),
  row("18b", "REST write with two Content-Type headers", ["duplicateHeaders"], one(restWrite({ headers: [JSON_CT, JSON_CT] })), [deny("invalid-action", "content-type", { rpc: GATE })]),
  row("18c", "REST write with a comma-merged Content-Type", [], one(restWrite({ headers: [["Content-Type", "application/json, application/json"]] })), [deny("invalid-action", "content-type")]),
  row("18d", "REST write with a non-JSON Content-Type", [], one(restWrite({ headers: [["Content-Type", "text/plain"]] })), [deny("invalid-action", "content-type", { rpc: GATE })]),

  // The cap of a REST write is the card's 64 KiB (#13872); rows 50a-50c are its refusals.
  row("19", "body of exactly the cap", [], one(restWrite({ body: AT_CARD_CAP })), [createdPending(1, restAction(AT_CARD_CAP))]),
  // [CPO P1] Refused before classification, a push still reads as a push (the provisional kind), with the push's own text.
  row("19b", "a push whose body() reports complete = false", [], one(pushReq(pushBody(), { complete: false })), [deny("body-too-large", null, { host: GH, kind: "git-push", git: PUSH_UNPARSED })]),
  // [F97] The decoded-size check is class-keyed, in step 5 after the gate: "0 RPCs" is zero approval RPCs (list/consume/create).
  row("20", "gzip git-push body decoding past the cap", [], one(pushReq(OVER_CAP_PUSH, { headers: [GZIP_CE] })), [deny("body-too-large", null, { host: GH, kind: "git-push", rpc: GATE, git: PUSH_UNPARSED })]),
  row("21", "invalid binding", [], one(apiRead(), { binding: "invalid" }), [deny("binding-invalid", null, { rpc: GATE })]),
  // [CTO R6] The stand-in is matched on bytes, which is exact only for printable ASCII: any other stand-in refuses, unread.
  row("21b", "a session whose credential stand-in is not printable ASCII", [], one(apiRead(), { standIn: "non-ascii" }), [deny("internal", "stand-in", { bodyRead: 0 })]),
  // [Fix round 2, security FR-S3] A stand-in that is no string refuses the same way: it never switches the scan off.
  row("21c", "a session whose credential stand-in is not a string", [], one(apiRead(), { standIn: "non-string" }), [deny("internal", "stand-in", { bodyRead: 0 })]),

  // --- Push options (F100; #14893: every option) ---------------------------------------------------------------------------------------------------
  ...(
    [
      ["22a", "fast_forward=yes"],
      ["22b", "fast_forward=no"],
      ["22c", "FAST-FORWARD=yes"],
      ["22d", "fast_forward"],
    ] as const
  ).map(([id, opt]) =>
    row(id, `push carrying the push option ${opt} (F100)`, [], one(pushReq(pushBody({ options: ["ci.skip", opt] }))), [
      deny("invalid-action", "push-option", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_GIT }),
    ]),
  ),
  // #14893: every push option is refused, with an approval of the same push present.
  row("22e", "the same push without a fast_forward option, approved", [], one(pushReq(pushBody({ options: ["ci.skip"] })), { rows: [{ status: "approved", action: pushAction(["ci.skip"]) }] }), [
    deny("invalid-action", "push-option", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_GIT }),
  ]),
  // [Review of #13848, security S2] Near-miss spellings of the name: non-alphanumerics removed and lowercased, it contains `fastforward`.
  ...(
    [
      ["22f", "fast_forward:yes"],
      ["22g", "server-fast-forward=yes"],
    ] as const
  ).map(([id, opt]) =>
    row(id, `push carrying the near-miss push option ${opt} (F100)`, [], one(pushReq(pushBody({ options: ["ci.skip", opt] }))), [
      deny("invalid-action", "push-option", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_GIT }),
    ]),
  ),
  // [Review of #13848, pattern F-p9] The parser's push-option shape is canonical.ts's: printable means no space.
  row("22h", "push carrying a push option with a space", [], one(pushReq(pushBody({ options: ["note with space"] }))), [
    deny("invalid-action", "receive-pack", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_UNPARSED }),
  ]),

  row("23", "inject read carrying Idempotency-Key", [], one(apiRead({ headers: [["Idempotency-Key", "conformance-key-1"]] })), [readInject({ stripped: ["idempotency-key"] })]),
  // [Review of #13848, pattern F-p3] Obligation 4 strips by the folded name (trimmed, lowercased, `_` as `-`), as row 11 reads overrides.
  row("23b", "inject read carrying idempotency_key", [], one(apiRead({ headers: [["idempotency_key", "conformance-key-1"]] })), [readInject({ stripped: ["idempotency-key"] })]),
  row("23c", "inject read carrying a padded Idempotency-Key name", ["rawHeaderNames"], one(apiRead({ headers: [[" Idempotency-Key ", "conformance-key-1"]] })), [readInject({ stripped: ["idempotency-key"] })]),

  row("23d", "inject read carrying another identity beside the token: each is dropped, in any spelling", [],
    one(apiRead({ headers: [["PROXY-Authorization", "Basic eA=="], ["Cookie", "user_session=x"], ["X_GitHub_OTP", "123456"], ["X-Kept", "1"]] })),
    [readInject({ stripped: ["cookie", "proxy-authorization", "x-github-otp"] })]),
  // Go's client sends a request again on a broken connection when it carries either name, so one approval could write twice (#14436).
  row("23e", "inject read carrying X-Idempotency-Key in mixed case, beside Idempotency-Key", [], one(apiRead({ headers: [["X-iDempotency-KEY", "conformance-key-1"], ["Idempotency-Key", "conformance-key-2"]] })), [readInject({ stripped: ["idempotency-key", "x-idempotency-key"] })]),
  row("23f", "approved REST write carrying both replay keys", [], one(restWrite({ headers: [JSON_CT, ["Idempotency-Key", "conformance-key-1"], ["X-Idempotency-Key", "conformance-key-2"], ["Cookie", "user_session=x"], ["X-GitHub-OTP", "123456"], ["Proxy-Authorization", "Basic eA=="]] }), { rows: [{ status: "approved", action: restAction() }] }), [
    { ...consumedInject(1, restAction(), PR_BODY), stripped: ["cookie", "idempotency-key", "proxy-authorization", "x-github-otp", "x-idempotency-key"] },
  ]),
  row("23g", "approved push carrying both replay keys", [], one(pushReq(pushBody(), { headers: [["Idempotency-Key", "conformance-key-1"], ["X-Idempotency-Key", "conformance-key-2"], ["Cookie", "user_session=x"], ["X-GitHub-OTP", "123456"], ["Proxy-Authorization", "Basic eA=="]] }), { rows: [{ status: "approved", action: pushAction() }] }), [
    { ...consumedInject(1, pushAction(), pushBody(), "git-push"), stripped: ["cookie", "idempotency-key", "proxy-authorization", "x-github-otp", "x-idempotency-key"] },
  ]),

  // --- Upload-pack reads ------------------------------------------------------------------------------------------------------
  ...(() => {
    const want = Buffer.concat([pkt(`want ${PUSHED.oid} multi_ack_detailed side-band-64k\n`), FLUSH, pkt("done\n")]);
    const UP_CT: [string, string] = ["Content-Type", "application/x-git-upload-pack-request"];
    const post = (body: Uint8Array, extra: Array<[string, string]> = []) => req({ method: "POST", host: GH, target: `/${REPO}.git/git-upload-pack`, body, headers: [UP_CT, ...extra] });
    const gzWant = gz(new Uint8Array(want));
    return [
      row("24a", "upload-pack GET info/refs?service=git-upload-pack", [], one(req({ host: GH, target: `/${REPO}.git/info/refs?service=git-upload-pack` })), [ROW_1]),
      row("24b", "upload-pack POST, identity", [], one(post(new Uint8Array(want))), [readInject({ upstreamBodySha256: sha256Hex(want) })]),
      row("24c", "upload-pack POST, gzip", [], one(post(gzWant, [GZIP_CE])), [readInject({ upstreamBodySha256: sha256Hex(gzWant) })]),
      // [F104] The upload-pack POST decodes gzip with git-push's decoder and limit, after the gate (GATE, F97): classify decodes it
      // once, and the stand-in check reads those decoded bytes before any inject (CTO R6). The raw bodies are far under the cap;
      // only the decoded size is over.
      row("24d", "upload-pack POST, gzip decoding past the cap (F104)", [], one(post(gz(new Uint8Array(VEND_BODY_CAP_BYTES + 1).fill(0x41)), [GZIP_CE])), [
        deny("body-too-large", null, { host: GH, rpc: GATE, git: UPLOAD_GIT }),
      ]),
      row("24e", "upload-pack POST, malformed gzip (F104)", [], one(post(new Uint8Array(Buffer.concat([Buffer.from(gzWant), Buffer.from("junk")])), [GZIP_CE])), [
        deny("invalid-action", "encoding", { host: GH, rpc: GATE, git: UPLOAD_GIT }),
      ]),
      // [F104] GET read routes are identity only.
      row("24f", "upload-pack GET info/refs carrying Content-Encoding: gzip (F104)", [], one(req({ host: GH, target: `/${REPO}.git/info/refs?service=git-upload-pack`, headers: [GZIP_CE] })), [
        deny("invalid-action", "encoding", { host: GH, rpc: GATE }),
      ]),
    ];
  })(),

  // --- Dep failures: deny with the dep's reason, no credential, no latch -----------------------------------------------------
  row("25", "readFlag throws", [], sends([apiRead(), apiRead()], { flag: ["throw", ON] }), [deny("flag-off", "read-failed", { rpc: rpc({ flag: 1 }) }), ROW_1]),
  // [CPO P1] A flag answer that fell back is a settings read failure: the retry-once text, no latch.
  row("25b", "readFlag falls back", [], sends([apiRead(), apiRead()], { flag: [{ on: false, subreason: "fell-back" }, ON] }), [deny("flag-off", "fell-back", { rpc: rpc({ flag: 1 }) }), ROW_1]),
  row("26", "readWebAccess throws", [], sends([apiRead(), apiRead()], { web: ["throw", true] }), [deny("approval-unavailable", "web-read-failed", { rpc: GATE }), ROW_1]),
  row(
    "27",
    "listLive times out",
    [],
    {
      world: { listLive: "hang", fakeTimers: true },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-hang", dep: "listLive" },
        { do: "advance", ms: VEND_LIST_DEADLINE_MS - 1, unsettled: ["A"] },
        { do: "advance", ms: 1, unsettled: [] },
        { do: "finish", id: "A" },
        { do: "send", req: apiRead() },
      ],
    },
    [decisionDeny("approval-unavailable", "list-timeout"), ROW_1],
  ),
  row(
    "28",
    "consume times out",
    [],
    {
      world: { consume: "hang", fakeTimers: true, rows: [{ status: "approved", action: restAction() }] },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-hang", dep: "consume" },
        { do: "advance", ms: VEND_CONSUME_DEADLINE_MS - 1, unsettled: ["A"] },
        { do: "advance", ms: 1, unsettled: [] },
        { do: "finish", id: "A" },
        { do: "send", req: apiRead() },
      ],
    },
    [decisionDeny("approval-unavailable", "consume-timeout", { rpc: rpc({ flag: 2, web: 1, list: 1, consume: 1 }), actionHash: actionHashOf(restAction()), auditApprovalIds: [approvalId(1)] }), ROW_1],
  ),
  row("29", "createVend throws", [], sends([restWrite(), apiRead()], { createVend: "throw" }), [
    deny("approval-unavailable", "rpc_error", {
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "approval-unavailable", "rpc_error")],
    }),
    ROW_1,
  ]),
  // [CTO 2026-12-11, Guard 7] The create never injects, so it is outside the revocation budget, but it has its own hook-side
  // deadline: without it the hook's channel waited 30 s. Refused as the dispatcher's own create timeout is (F60).
  row(
    "29b",
    "createVend never answers",
    [],
    {
      world: { createVend: "hang", fakeTimers: true },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-hang", dep: "createVend" },
        { do: "advance", ms: VEND_CREATE_HOOK_DEADLINE_MS - 1, unsettled: ["A"] },
        { do: "advance", ms: 1, unsettled: [] },
        { do: "finish", id: "A" },
        { do: "send", req: apiRead() },
      ],
    },
    [
      deny("approval-unavailable", "create-timeout", {
        rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
        audits: [auditOf("decision", "no-approval"), auditOf("intercept", "approval-unavailable", "create-timeout")],
      }),
      ROW_1,
    ],
  ),
  row("30", "actionHashKey throws", [], sends([restWrite(), apiRead()], { actionHashKey: "throw" }), [
    decisionDeny("approval-unavailable", "key-unavailable", { rpc: rpc({ flag: 2, web: 1 }) }),
    ROW_1,
  ]),
  {
    ...row("31", "decide() itself rejects (adapter harness only)", [], sends([apiRead(), apiRead()], { decideFault: "reject-once" }), [
      deny("internal", null, { audits: [], bodyRead: 0 }),
      ROW_1,
    ]),
    adapterOnly: true,
  },
  // [Review of #13848, obs P2-4] An exception inside the core (a dep answer that throws when read): internal/exception, audited.
  row("31b", "an exception inside the core", [], one(apiRead(), { flag: ["throw-on-read"] }), [deny("internal", "exception", { rpc: rpc({ flag: 1 }) })]),

  // --- Create refusals ---------------------------------------------------------------------------------------------------------
  row("32a", "createVend refuses cap (conversation)", [], one(restWrite(), { rows: [{ status: "pending", count: 5 }] }), [
    deny("cap", null, {
      ctx: { capScope: "conversation" },
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "cap")],
      actionHash: actionHashOf(restAction()),
    }),
  ]),
  row("32b", "createVend refuses cap (workspace)", [], one(restWrite(), { rows: [{ status: "pending", count: 20, conversation: "other" }] }), [
    deny("cap", null, {
      ctx: { capScope: "workspace" },
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "cap")],
      actionHash: actionHashOf(restAction()),
    }),
  ]),
  row("32c", "createVend refuses denied-recently", [], one(restWrite(), { rows: [{ status: "rejected", action: restAction(), decidedAgoMs: 10 * 60_000 }] }), [
    deny("denied-recently", null, {
      ctx: { liftsAt: "10:50 UTC" },
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "denied-recently")],
      actionHash: actionHashOf(restAction()),
    }),
  ]),

  // [Fix round 2, data P3-3] The world's create as migration 198 writes it: an expired pending row holds no cap slot, and a
  // revoke's block runs from `revoked_at` (COALESCE(revoked_at, decided_at)), not from the approval's own decision.
  row("32f", "expired pending rows hold no cap slot (mig 198: `expires_at > now()`)", [], one(restWrite(), { rows: [{ status: "pending", count: 5, expiresInMs: -60_000 }] }), [
    createdPending(6, restAction()),
  ]),
  row("32g", "a revoke blocks for an hour from the revoke, not from the approval", [], one(restWrite(), { rows: [{ status: "rejected", action: restAction(), decidedAgoMs: 2 * 3_600_000, revokedAgoMs: 10 * 60_000 }] }), [
    deny("denied-recently", null, {
      ctx: { liftsAt: "10:50 UTC" },
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "denied-recently")],
      actionHash: actionHashOf(restAction()),
    }),
  ]),

  // [Review of #13848, obs P2-3, pattern F-p2; CTO R4] The create answered a row of another action (CTO F54): `create-mismatch`,
  // told apart from a payload that did not parse (`bad_payload`). The verdict and the audit line carry the same kept value.
  row("32d", "createVend answers a row bound to another action", [], one(restWrite(), { createVend: "mismatched-row" }), [
    deny("approval-unavailable", "create-mismatch", {
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "approval-unavailable", "create-mismatch")],
      actionHash: actionHashOf(restAction()),
    }),
  ]),
  // [Review of #13848, obs P2-4] An outcome no create produces: internal/create-outcome.
  row("32e", "createVend answers an unknown outcome", [], one(restWrite(), { createVend: "garbage" }), [
    deny("internal", "create-outcome", {
      rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
      audits: [auditOf("decision", "no-approval"), auditOf("intercept", "internal", "create-outcome")],
    }),
  ]),

  row("33", "pending, then approved in the world, then retry", [], { steps: [{ do: "send", req: restWrite() }, { do: "approve-created" }, { do: "send", req: restWrite() }] }, [
    createdPending(1, restAction()),
    consumedInject(1, restAction(), PR_BODY),
  ]),
  // [CTO R4] The create hashes with another key than the hook's lookup: the lookup never finds the row. A retry while the row is
  // pending is an ordinary pending reply; once the Owner approved it, the create's conflict answers an APPROVED row the lookup
  // missed, and the core refuses approval-unavailable / hash-divergence: never pending, never a consume, never an allow (CLO L3).
  row(
    "33b",
    "the create hashes with another key than the lookup: retry while pending, approve, retry",
    [],
    {
      world: { createKey: "divergent" },
      steps: [{ do: "send", req: restWrite() }, { do: "send", req: restWrite() }, { do: "approve-created" }, { do: "send", req: restWrite() }],
    },
    [
      createdPending(1, restAction(), { actionHash: divergentActionHashOf(restAction()) }),
      { ...createdPending(1, restAction(), { actionHash: divergentActionHashOf(restAction()) }), rowsCreated: 0 },
      deny("approval-unavailable", "hash-divergence", {
        rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
        audits: [auditOf("decision", "no-approval"), auditOf("intercept", "approval-unavailable", "hash-divergence")],
        // The audit line names the approved row the lookup could not find.
        auditApprovalIds: [approvalId(1)],
        actionHash: divergentActionHashOf(restAction()),
      }),
    ],
  ),
  row("34", "approved row expires between list and consume", [], one(restWrite(), { rows: [{ status: "approved", action: restAction(), expiresInMs: 30_000 }], afterList: { advanceClockMs: 60_000 } }), [
    decisionDeny("consume-failed", "expired", { rpc: rpc({ flag: 2, web: 1, list: 1, consume: 1 }), actionHash: actionHashOf(restAction()), auditApprovalIds: [approvalId(1)] }),
  ]),
  row(
    "35",
    "two concurrent identical writes against one approved row",
    [],
    {
      world: { rows: [{ status: "approved", action: restAction() }], barrier: { listLive: 2 } },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "start", id: "B", req: restWrite() },
        { do: "finish", id: "A" },
        { do: "finish", id: "B" },
      ],
    },
    // [F102] Exactly one inject; B lost the consume race and is denied, with no row created (barrier kept: both list before
    // either consumes). B's agent text sends a retry to row 13 (a new card with the afterUsedApproval copy), never a re-list.
    [
      consumedInject(1, restAction(), PR_BODY),
      decisionDeny("consume-failed", "already_consumed", { rpc: rpc({ flag: 2, web: 1, list: 1, consume: 1 }), actionHash: actionHashOf(restAction()), auditApprovalIds: [approvalId(1)] }),
    ],
  ),
  row("36", "two live rows match", [], one(restWrite(), { rows: [{ status: "approved", action: restAction(), count: 2 }] }), [decisionDeny("ambiguous-approval", null)]),

  // --- Other inject hosts and unlisted writes --------------------------------------------------------------------------------
  row("37a", "codeload.github.com GET (allowlisted)", [], one(req({ host: CODELOAD, target: `/${REPO}/tar.gz/refs/heads/main` })), [ROW_1]),
  row("37b", "uploads.github.com POST", [], one(req({ method: "POST", host: UPLOADS, target: `/repos/${REPO}/releases/1/assets?name=a.txt`, body: utf8("asset"), headers: [["Content-Type", "text/plain"]] })), [
    deny("unclassified", null, { host: UPLOADS, rpc: GATE }),
  ]),
  row("37c", "a DELETE not in VEND_REST_ENDPOINTS", [], one(req({ method: "DELETE", target: `/repos/${REPO}/issues/comments/1` })), [deny("unclassified", null, { rpc: GATE })]),

  // --- Host spelling (F90) ---------------------------------------------------------------------------------------------------
  row("38a", "host spelling API.GITHUB.COM normalizes", [], one(apiRead({ host: "API.GITHUB.COM", connectTarget: "API.GITHUB.COM:443", sni: API })), [ROW_1]),
  row("38b", "host spelling api.github.com. normalizes", [], one(apiRead({ host: "api.github.com.", connectTarget: `${API}:443`, sni: API })), [ROW_1]),
  row("38c", "host spelling api.github.com:443 normalizes", [], one(apiRead({ host: `${API}:443`, connectTarget: `${API}:443`, sni: API, hostHeader: API })), [ROW_1]),
  ...(
    [
      ["38d", `${API}:8443`, []],
      ["38e", `${API}:0443`, ["rawAuthority"]],
      ["38f", `${API}.:443`, ["rawAuthority"]],
      ["38g", "api..github.com", []],
      ["38h", `user@${API}`, ["rawAuthority"]],
      ["38i", "ａｐｉ.github.com", ["rawAuthority"]],
      ["38j", "ⓐpi.github.com", ["rawAuthority"]],
    ] as const satisfies ReadonlyArray<readonly [string, string, readonly TableCapability[]]>
  ).map(([id, spelling, requires]) =>
    row(id, `host spelling ${JSON.stringify(spelling)} is refused, never passed through`, requires, one(apiRead({ host: spelling, connectTarget: `${API}:443`, sni: API })), [
      deny("not-allowlisted", "host-spelling", { host: null, bodyRead: 0 }),
    ]),
  ),

  // --- The credential stand-in outside Authorization (F95) ------------------------------------------------------------------
  ...(
    [
      ["39a", "in the body", restWrite({ body: utf8(`{"title":"${STAND_IN}"}`) }), []],
      ["39b", "in the body, percent-encoded", restWrite({ body: utf8(`{"title":"${pct(STAND_IN)}"}`) }), []],
      ["39c", "in the query", restWrite({ target: `${PULLS}?t=${STAND_IN}` }), []],
      ["39d", "in the query, percent-encoded", restWrite({ target: `${PULLS}?t=${pct(STAND_IN)}` }), []],
      ["39e", "in a non-auth header", restWrite({ headers: [JSON_CT, ["X-Conformance", STAND_IN]] }), []],
      ["39f", "in a second Authorization header", restWrite({ headers: [JSON_CT, ["Authorization", `Bearer ${STAND_IN}`]] }), ["duplicateHeaders"]],
      ["39g", "base64 at alignment 0", restWrite({ body: utf8(`{"t":"${b64(STAND_IN)}"}`) }), []],
      ["39h", "base64 at alignment 1", restWrite({ body: utf8(`{"t":"${b64(`x${STAND_IN}`)}"}`) }), []],
      ["39i", "base64 at alignment 2", restWrite({ body: utf8(`{"t":"${b64(`xy${STAND_IN}`)}"}`) }), []],
      ["39j", "in Basic form in another header", restWrite({ headers: [JSON_CT, ["X-Forwarded-Authorization", `Basic ${b64(`x-access-token:${STAND_IN}`)}`]] }), []],
    ] as const
  ).map(([id, where, r, requires]) =>
    row(id, `the stand-in ${where}`, requires, one(r), [deny("invalid-action", "placeholder-position", { host: r.host })]),
  ),
  // [CTO R6] Inside a gzip body: found in the bytes classify decoded, after the gate and before any approval read or inject.
  row("39k", "the stand-in in a gzip push body, decoded", [], one(pushReq(gz(pushBody({ caps: [...DEFAULT_CAPS, `session-id=${STAND_IN}`] })), { headers: [GZIP_CE] })), [
    deny("invalid-action", "placeholder-position", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_GIT }),
  ]),
  row(
    "39l",
    "the stand-in in a gzip upload-pack POST body, decoded",
    [],
    one(req({ method: "POST", host: GH, target: `/${REPO}.git/git-upload-pack`, body: gz(utf8(`0032want ${STAND_IN}\n`)), headers: [["Content-Type", "application/x-git-upload-pack-request"], GZIP_CE] })),
    [deny("invalid-action", "placeholder-position", { host: GH, rpc: GATE, git: UPLOAD_GIT })],
  ),

  // --- Framing ----------------------------------------------------------------------------------------------------------------
  ...(
    [
      ["40a", "Transfer-Encoding with Content-Length", restWrite({ headers: [JSON_CT, ["Transfer-Encoding", "chunked"]] }), []],
      ["40b", "a duplicate Content-Length", restWrite({ headers: [JSON_CT, ["Content-Length", String(PR_BODY.length)]] }), ["duplicateHeaders"]],
      ["40c", "Content-Length different from the body length", restWrite({ contentLength: false, headers: [JSON_CT, ["Content-Length", String(PR_BODY.length + 1)]] }), []],
      ["40d", "Transfer-Encoding: gzip, chunked", restWrite({ contentLength: false, headers: [JSON_CT, ["Transfer-Encoding", "gzip, chunked"]] }), []],
      ["40e", "Connection: content-length", restWrite({ headers: [JSON_CT, ["Connection", "keep-alive, content-length"]] }), []],
      // PR-3e M1: after a 101 the injector stops reading requests, so later bytes would reach GitHub unjudged.
      ["40f", "an Upgrade header on a read", req({ target: PULLS, headers: [["Connection", "Upgrade"], ["Upgrade", "websocket"]] }), []],
      ["40g", "an Upgrade header without a Connection token", restWrite({ headers: [JSON_CT, ["Upgrade", "h2c"]] }), []],
      ["40h", "upgrade as a Connection token without an Upgrade header", req({ target: PULLS, headers: [["Connection", "keep-alive, Upgrade"]] }), []],
    ] as const
  ).map(([id, what, r, requires]) => row(id, `framing: ${what}`, requires, one(r), [deny("invalid-action", "framing")])),

  // --- Latch race (F96) ------------------------------------------------------------------------------------------------------
  row(
    "41a",
    "latch race: a write held inside decideVend's flag read; another request latches; the write resumes after consuming",
    [],
    {
      world: { flag: [ON, { defer: "A-decision-flag" }, FLAG_OFF], rows: [{ status: "approved", action: restAction() }] },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-deferred", name: "A-decision-flag" },
        { do: "send", req: apiRead() },
        { do: "resolve-deferred", name: "A-decision-flag", value: ON },
        { do: "finish", id: "A" },
      ],
    },
    [
      deny("session-restart-required", "flag-off", {
        rpc: rpc({ flag: 2, web: 1, list: 1, consume: 1 }),
        audits: ["vended:decision", auditOf("intercept", "session-restart-required", "flag-off")],
        // [Review of #13848, obs P2-1] The refusal names the approval it left spent, not only the vended line.
        auditApprovalIds: [approvalId(1), approvalId(1)],
        actionHash: actionHashOf(restAction()),
        rowsConsumed: 1,
      }),
      deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) }),
    ],
  ),
  row(
    "41b",
    "latch race: a read held at the gate's flag read; another request latches; the read resumes",
    [],
    {
      world: { flag: [{ defer: "A-gate-flag" }, FLAG_OFF] },
      steps: [
        { do: "start", id: "A", req: apiRead() },
        { do: "await-deferred", name: "A-gate-flag" },
        { do: "send", req: apiRead() },
        { do: "resolve-deferred", name: "A-gate-flag", value: ON },
        { do: "finish", id: "A" },
      ],
    },
    [deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) }), deny("flag-off", "off", { rpc: rpc({ flag: 1 }) })],
  ),
  // [Review of #13848, quality P2-a, structural P2] F96 "after every await": one row per remaining await of the core.
  row(
    "41c",
    "latch race: a read held at the gate's web-access read; another request latches; the read resumes",
    [],
    {
      world: { flag: [ON, FLAG_OFF], web: [{ defer: "A-gate-web" }, true] },
      steps: [
        { do: "start", id: "A", req: apiRead() },
        { do: "await-deferred", name: "A-gate-web" },
        { do: "send", req: apiRead() },
        { do: "resolve-deferred", name: "A-gate-web", value: true },
        { do: "finish", id: "A" },
      ],
    },
    [deny("session-restart-required", "flag-off", { rpc: GATE }), deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) })],
  ),
  row(
    "41d",
    "latch race: a write held inside decideVend's list; another request latches; the list answers no row",
    [],
    {
      world: { flag: [ON, ON, FLAG_OFF], deferDep: { listLive: "A-list" } },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-deferred", name: "A-list" },
        { do: "send", req: apiRead() },
        { do: "release-deferred", name: "A-list" },
        { do: "finish", id: "A" },
      ],
    },
    [
      // No create: the latch is re-checked before createVend, so no card reaches the Owner.
      deny("session-restart-required", "flag-off", {
        rpc: rpc({ flag: 2, web: 1, list: 1 }),
        audits: [auditOf("decision", "no-approval"), auditOf("intercept", "session-restart-required", "flag-off")],
      }),
      deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) }),
    ],
  ),
  row(
    "41e",
    "latch race: a write held inside createVend; another request latches; the create answers",
    [],
    {
      world: { flag: [ON, ON, FLAG_OFF], deferDep: { createVend: "A-create" } },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-deferred", name: "A-create" },
        { do: "send", req: apiRead() },
        { do: "release-deferred", name: "A-create" },
        { do: "finish", id: "A" },
      ],
    },
    [
      // The create already in flight files its row (the core cannot recall it); the answer is the latch, never `pending`.
      deny("session-restart-required", "flag-off", {
        rpc: rpc({ flag: 2, web: 1, list: 1, create: 1 }),
        audits: [auditOf("decision", "no-approval"), auditOf("intercept", "session-restart-required", "flag-off")],
        actionHash: actionHashOf(restAction()),
        rowsCreated: 1,
      }),
      deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) }),
    ],
  ),
  // [Review of #13848 fix round 2, CTO T6] The latch is re-checked on every outcome after decideVend: a session that latched
  // while its lookup answered `pending` is told to restart, never "still waiting". Two lines, the 41a shape.
  row(
    "41f",
    "latch race: a write held inside decideVend's list; another request latches; the list answers a pending row",
    [],
    {
      world: { flag: [ON, ON, FLAG_OFF], rows: [{ status: "pending", action: restAction() }], deferDep: { listLive: "A-list" } },
      steps: [
        { do: "start", id: "A", req: restWrite() },
        { do: "await-deferred", name: "A-list" },
        { do: "send", req: apiRead() },
        { do: "release-deferred", name: "A-list" },
        { do: "finish", id: "A" },
      ],
    },
    [
      deny("session-restart-required", "flag-off", {
        rpc: rpc({ flag: 2, web: 1, list: 1 }),
        audits: [auditOf("decision", "pending"), auditOf("intercept", "session-restart-required", "flag-off")],
        // The decision's pending line names the row it found; the latched refusal names none (nothing was spent).
        auditApprovalIds: [approvalId(1)],
      }),
      deny("session-restart-required", "flag-off", { rpc: rpc({ flag: 1 }) }),
    ],
  ),

  // --- Request-target forms --------------------------------------------------------------------------------------------------
  ...(
    [
      ["42a", "dot-segments", `/repos/${REPO}/../../victim/r`, ["rawTarget"]],
      ["42b", "%2e%2e", `/repos/${REPO}/%2e%2e/%2e%2e/victim/r`, ["rawTarget"]],
      ["42c", "%2f", `/repos/acme%2fwidgets/issues`, []],
      ["42d", "a backslash", `/repos/${REPO}\\issues`, ["rawTarget"]],
      ["42e", "//", `/repos//${REPO}/issues`, []],
      ["42f", ";", `/repos/${REPO}/issues;x=1`, []],
      ["42g", "#", `/repos/${REPO}/issues#x`, ["rawTarget"]],
      ["42h", "non-ASCII", `/repos/${REPO}/issues/é`, ["rawTarget"]],
      ["42i", "absolute-form", `https://${API}/repos/${REPO}/issues`, ["rawTarget"]],
      ["42j", "*", "*", ["rawTarget"]],
    ] as const satisfies ReadonlyArray<readonly [string, string, string, readonly TableCapability[]]>
  ).map(([id, what, target, requires]) => row(id, `request-target: ${what}`, requires, one(apiRead({ target })), [deny("invalid-action", "request-target")])),
  row("42k", "/{o}/{r}.wiki.git/info/refs with o/r allowlisted: the wiki is its own repository, read without the token", ["forward"], one(req({ host: GH, target: `/${REPO}.wiki.git/info/refs?service=git-upload-pack` })), [
    forwarded(),
  ]),

  // --- Method exactness: none is a read --------------------------------------------------------------------------------------
  ...(
    [
      ["43a", "get", apiRead({ method: "get" }), ["rawMethod"]],
      ["43b", "Post", restWrite({ method: "Post" }), ["rawMethod"]],
      ["43c", "OPTIONS", apiRead({ method: "OPTIONS" }), []],
      ["43d", "PROPFIND", apiRead({ method: "PROPFIND" }), []],
      ["43e", "TRACE", apiRead({ method: "TRACE" }), ["rawMethod"]],
    ] as const satisfies ReadonlyArray<readonly [string, string, RequestSpec, readonly TableCapability[]]>
  ).map(([id, m, r, requires]) => row(id, `method ${m} on an allowlisted path takes the write path`, requires, one(r), [deny("unclassified", null, { rpc: GATE })])),

  // --- git-push parse differential --------------------------------------------------------------------------------------------
  ...(() => {
    const plain = pushBody();
    const gzPlain = gz(plain);
    const enc = (ce: string): [string, string] => ["Content-Encoding", ce];
    const cases: Array<[string, string, RequestSpec, ConformanceRow["requires"], string | null]> = [
      ["44a", "multi-member gzip", pushReq(new Uint8Array(Buffer.concat([gzipSync(plain.subarray(0, 20)), gzipSync(plain.subarray(20))])), { headers: [GZIP_CE] }), [], "encoding"],
      ["44b", "trailing bytes after gzip", pushReq(new Uint8Array(Buffer.concat([gzPlain, Buffer.from("junk")])), { headers: [GZIP_CE] }), [], "encoding"],
      ["44c", "x-gzip", pushReq(gzPlain, { headers: [enc("x-gzip")] }), [], "encoding"],
      ["44d", "GZIP", pushReq(gzPlain, { headers: [enc("GZIP")] }), [], "encoding"],
      ["44e", "gzip, identity", pushReq(gzPlain, { headers: [enc("gzip, identity")] }), [], "encoding"],
      ["44f", "two Content-Encoding headers", pushReq(gzPlain, { headers: [GZIP_CE, GZIP_CE] }), ["duplicateHeaders"], "encoding"],
      ["44g", "deflate", pushReq(gzPlain, { headers: [enc("deflate")] }), [], "encoding"],
      ["44h", "br", pushReq(gzPlain, { headers: [enc("br")] }), [], "encoding"],
      ["44i", "a push-cert section", pushReq(new Uint8Array(Buffer.concat([pkt("push-cert\0report-status\n"), pkt("certificate version 0.1\n"), FLUSH, PUSH_PACK]))), [], "receive-pack"],
      ["44j", "uppercase pkt-line hex", pushReq(new Uint8Array(Buffer.concat([Buffer.from("00AA"), HEX_LETTER_PUSH.subarray(4)]))), [], "receive-pack"],
      ["44k", "malformed pkt-line hex", pushReq(new Uint8Array(Buffer.concat([Buffer.from("zzzz"), Buffer.from(plain).subarray(4)]))), [], "receive-pack"],
    ];
    return cases.map(([id, what, r, requires, sub]) =>
      row(id, `git-push parse differential: ${what}`, requires, one(r), [deny("invalid-action", sub, { host: GH, kind: "git-push", rpc: GATE, git: PUSH_UNPARSED })]),
    );
  })(),
  // [F104] GET read routes are identity only: a read carrying Content-Encoding: gzip (the plan's "44+").
  row("44l", "an api.github.com GET read carrying Content-Encoding: gzip (F104)", [], one(apiRead({ headers: [GZIP_CE] })), [deny("invalid-action", "encoding", { rpc: GATE })]),
  row("44m", "a codeload.github.com GET carrying Content-Encoding: gzip (F104)", [], one(req({ host: CODELOAD, target: `/${REPO}/tar.gz/refs/heads/main`, headers: [GZIP_CE] })), [
    deny("invalid-action", "encoding", { host: CODELOAD, rpc: GATE }),
  ]),

  // --- Negative discovery shapes: never push-discovery -----------------------------------------------------------------------
  ...(
    [
      ["45a", "a duplicate service=", req({ host: GH, target: `/${REPO}.git/info/refs?service=git-receive-pack&service=git-receive-pack` }), "unclassified", null],
      ["45b", "an extra query parameter", req({ host: GH, target: `/${REPO}.git/info/refs?service=git-receive-pack&x=1` }), "unclassified", null],
      ["45c", "a trailing slash", req({ host: GH, target: `/${REPO}.git/info/refs/?service=git-receive-pack` }), "unclassified", null],
      ["45d", "a query on the receive-pack POST", pushReq(latin1("0000"), { target: `/${REPO}.git/git-receive-pack?x=1` }), "unclassified", null],
      ["45e", "the upload-pack path with service=git-receive-pack", req({ host: GH, target: `/${REPO}.git/git-upload-pack?service=git-receive-pack` }), "unclassified", null],
      ["45f", "a gzipped 0000", pushReq(gz(latin1("0000")), { headers: [GZIP_CE] }), "invalid-action", "git-push"],
    ] as const
  ).map(([id, what, r, reason, kind]) =>
    row(id, `negative discovery shape: ${what}`, [], one(r), [
      // 45f is a receive-pack POST with no ref update (`receive-pack`, obs N2): a git reply with nothing to echo (side-band 3).
      // 45a-45c and 45e are GETs: the unclassified read text (#13871, CPO P-c); the core cannot tell them from a read.
      deny(reason, id === "45f" ? "receive-pack" : null, {
        host: GH,
        kind: kind ?? "rest",
        rpc: GATE,
        ...(id === "45f" ? { git: PUSH_UNPARSED } : {}),
        ...(r.method === "GET" ? { ctx: { read: true } } : {}),
      }),
    ]),
  ),

  // --- A REST body the Owner's card cannot show whole (#13872): refused with no approval read, row or card ---------------------
  row("50a", "a REST body of exactly the 3 MiB transport cap", [], one(restWrite({ body: AT_CAP })), [deny("body-too-large", "body-over-card-cap", { rpc: GATE })]),
  row("50b", "a valid REST body one byte over the card's 64 KiB", [], one(restWrite({ body: prBodyOf(CARD_CAP_BYTES + 1) })), [deny("body-too-large", "body-over-card-cap", { rpc: GATE })]),
  row("50c", "a REST body with a member sent twice", [], one(restWrite({ body: utf8('{"title":"Shown","title":"Sent","head":"feature","base":"main"}') })), [
    deny("invalid-action", "body-not-showable", { rpc: GATE }),
  ]),

  // --- body() consistency (F98) ------------------------------------------------------------------------------------------------
  row("46", "a body() source that would return different bytes on a second call", [], one(restWrite({ body: ROW46_FIRST, secondBody: ROW46_SECOND }), { rows: [{ status: "approved", action: restAction(ROW46_FIRST) }] }), [
    consumedInject(1, restAction(ROW46_FIRST), ROW46_FIRST),
  ]),

  // --- The git reply's capabilities (CTO R1, as amended by T2) -----------------------------------------------------------------
  // Side-band only when the push asked for it; `ng` lines only when it asked for report-status. Report-status without
  // side-band: the plain report-status stream (the `ng` lines, no text). Side-band without report-status: the 403 text reply,
  // because any 200 there makes git advance the agent's tracking ref (measured, T2).
  ...(
    [
      ["47a", "report-status without side-band: the plain report-status reply", ["report-status", "object-format=sha1", "agent=git/2.47.0"], PUSH_PLAIN_REPORT],
      ["47b", "side-band (1000-byte frames) and report-status", ["report-status", "side-band", "object-format=sha1", "agent=git/2.47.0"], PUSH_GIT],
      ["47c", "report-status-v2 and side-band-64k", ["report-status-v2", "side-band-64k", "object-format=sha1", "agent=git/2.47.0"], PUSH_GIT],
      ["47d", "side-band-64k without report-status: the 403 text reply", ["side-band-64k", "object-format=sha1", "agent=git/2.47.0"], undefined],
    ] as const
  ).map(([id, what, caps, git]) =>
    row(id, `a pending push asking ${what}`, [], one(pushReq(pushBody({ caps }))), [
      createdPending(1, pushAction(undefined, caps), { host: GH, kind: "git-push", ...(git ? { git } : {}) }),
    ]),
  ),

  // --- Repository case (CTO R5) ------------------------------------------------------------------------------------------------
  // Only the owner and repo segments are lowercased, for matching and hashing; the forwarded request-target is the one sent.
  row("48a", "a REST write naming the repository in mixed case spends the lowercase write's approval", [], one(restWrite({ target: "/repos/Acme/Widgets/pulls" }), { rows: [{ status: "approved", action: restAction() }] }), [
    consumedInject(1, restAction(), PR_BODY),
  ]),
  row("48b", "a REST write naming the repository in mixed case files the lowercase write's action", [], one(restWrite({ target: "/repos/Acme/Widgets/pulls" })), [createdPending(1, restAction())]),

  // --- #13871: GitHub reads that work with the flag off (CTO G1-G3; CPO P-a..P-c; CLO L1) ----------------------------------
  // Refused until PR-3e; the listed reads now go on without the token (CTO E2, E3), the write stays refused (verdict-freeze.test.ts).
  ...(
    [
      ["49a", "GET /search/issues", apiRead({ target: "/search/issues?q=is%3Aopen" })],
      ["49b", "GET /rate_limit", apiRead({ target: "/rate_limit" })],
      ["49c", "GET /repositories/<id>/contents", apiRead({ target: "/repositories/123456/contents/README.md" })],
    ] as const
  ).map(([id, what, r]) => row(id, `no repository in the bytes: ${what}`, ["forward"], one(r), [forwarded()])),
  ...(
    [
      ["49d", "a write with no repository (POST /user/repos)", restWrite({ target: "/user/repos", body: utf8('{"name":"synthesized"}') })],
    ] as const
  ).map(([id, what, r]) => row(id, `no repository in the bytes: ${what}`, [], one(r), [deny("not-allowlisted", "no-repository", { rpc: GATE })])),
  // `_method` in a query value no longer refuses a GET or HEAD (PR-3e, CTO E13, CLO L2): the four reads #13871 lists. In a key,
  // or beside an override header, it is refused as before, with the P-a read text (49i; 52a, 52b).
  row("49e", "`_method` in a value: gh search code payment_method", ["forward"], one(apiRead({ target: "/search/code?q=payment_method" })), [forwarded()]),
  row("49f", "`_method` in a value: a search for REQUEST_METHOD limited with repo:", ["forward"], one(apiRead({ target: `/search/code?q=REQUEST_METHOD+repo:${REPO}` })), [forwarded()]),
  row("49g", "`_method` in a value: a contents read on a branch named fix/request_method", [], one(apiRead({ method: "HEAD", target: `/repos/${REPO}/contents/README.md?ref=fix/request_method` })), [readInject()]),
  row("49h", "`_method` in a value: a commits read with path app/models/payment_method.rb", [], one(apiRead({ target: `/repos/${REPO}/commits?path=app/models/payment_method.rb` })), [readInject()]),
  ...(
    [
      ["49i", "a GET carrying X-HTTP-Method-Override", apiRead({ headers: [["X-HTTP-Method-Override", "GET"]] })],
    ] as const
  ).map(([id, what, r]) => row(id, `method override on a read: ${what}`, [], one(r), [deny("invalid-action", "method-override", { ctx: { read: true } })])),
  // An own repository's github.com read that matches no read rule: it goes on without the token (PR-3e, CTO E3).
  ...(
    [
      ["49j", "a source archive URL", req({ host: GH, target: `/${REPO}/archive/main.tar.gz` })],
      ["49k", "a release asset URL", req({ host: GH, target: `/${REPO}/releases/download/v1.0.0/widgets.tgz` })],
    ] as const
  ).map(([id, what, r]) => row(id, `an own-repository read with no rule: ${what}`, ["forward"], one(r), [forwarded()])),
  // A batch that names no object is refused as before (`unclassified`); one that names some is a read (PR-3e, row 53a).
  row("49l", "a Git LFS download batch POST with no object", [], one(req({ method: "POST", host: GH, target: `/${REPO}.git/info/lfs/objects/batch`, body: utf8('{"operation":"download","objects":[]}'), headers: [["Content-Type", "application/vnd.git-lfs+json"]] })), [
    deny("unclassified", null, { host: GH, lfs: true, rpc: GATE }),
  ]),

  // --- PR-3e: reads that go on without the token (CTO E1 to E4, O4; Guard 1) ---------------------------------------------------
  ...(
    [
      ["55a", "another repository, api HEAD", apiRead({ method: "HEAD", target: "/repos/other/repo/issues" })],
      ["55b", "another repository, github.com GET", req({ host: GH, target: "/other/repo/raw/main/README.md" })],
      ["55c", "another repository, github.com HEAD", req({ method: "HEAD", host: GH, target: "/other/repo/releases/download/v1/a.tgz" })],
      ["55d", "another repository, codeload GET", req({ host: CODELOAD, target: "/other/repo/tar.gz/refs/heads/main" })],
      ["55e", "another repository, codeload HEAD", req({ method: "HEAD", host: CODELOAD, target: "/other/repo/tar.gz/refs/heads/main" })],
      ["55f", "no repository, github.com GET", req({ host: GH, target: "/other" })],
      ["55g", "another repository's upload-pack discovery", req({ host: GH, target: "/other/repo.git/info/refs?service=git-upload-pack" })],
      ["55h", "an own source archive, HEAD", req({ method: "HEAD", host: GH, target: `/${REPO}/archive/main.tar.gz` })],
    ] as const
  ).map(([id, what, r]) => row(id, `forward: ${what}`, ["forward"], one(r), [forwarded()])),
  row("55i", "forward: a client that sent no Authorization", ["forward"], one(apiRead({ target: "/repos/other/repo/issues", auth: false })), [forwarded({ stripped: [] })]),
  row(
    "55j",
    "forward: every identity header is dropped, in any spelling; the rest stays",
    ["forward"],
    one(
      apiRead({
        target: "/repos/other/repo/issues",
        headers: [["PROXY-Authorization", "Basic eA=="], ["Cookie", "user_session=x"], ["X_GitHub_OTP", "123456"], ["idempotency_key", "conformance-key-1"], ["X_Idempotency_Key", "conformance-key-2"], ["X-Kept", "1"]],
      }),
    ),
    [forwarded({ stripped: ["authorization", "cookie", "idempotency-key", "proxy-authorization", "x-github-otp", "x-idempotency-key"] })],
  ),
  ...(() => {
    const want = new Uint8Array(Buffer.concat([pkt(`want ${PUSHED.oid} multi_ack_detailed side-band-64k\n`), FLUSH, pkt("done\n")]));
    const clone = (body: Uint8Array, extra: Array<[string, string]> = []) =>
      req({ method: "POST", host: GH, target: "/other/repo.git/git-upload-pack", body, headers: [["Content-Type", "application/x-git-upload-pack-request"], ...extra] });
    const gzWant = gz(want);
    return [
      row("55k", "forward: another repository's upload-pack POST, identity", ["forward"], one(clone(want)), [forwarded({ upstreamBodySha256: sha256Hex(want) })]),
      row("55l", "forward: another repository's upload-pack POST, gzip", ["forward"], one(clone(gzWant, [GZIP_CE])), [forwarded({ upstreamBodySha256: sha256Hex(gzWant) })]),
      row("55m", "another repository's upload-pack POST whose gzip body holds the stand-in", [], one(clone(gz(utf8(`x${STAND_IN}x`)), [GZIP_CE])), [
        deny("invalid-action", "placeholder-position", { host: GH, rpc: GATE, git: UPLOAD_GIT }),
      ]),
      row("55n", "another repository's upload-pack POST, malformed gzip", [], one(clone(want, [GZIP_CE])), [deny("invalid-action", "encoding", { host: GH, rpc: GATE, git: UPLOAD_GIT })]),
    ];
  })(),
  // O4: a GET or HEAD with a body keeps the refusal it had.
  ...(
    [
      ["55o", "another repository, GET", apiRead({ target: "/repos/other/repo/issues", body: utf8("x") }), API, "not-allowlisted", "outside-allowlist"],
      ["55p", "another repository, HEAD", apiRead({ method: "HEAD", target: "/repos/other/repo/issues", body: utf8("x") }), API, "not-allowlisted", "outside-allowlist"],
      ["55q", "no repository, GET", apiRead({ target: "/rate_limit", body: utf8("x") }), API, "not-allowlisted", "no-repository"],
      ["55r", "an own source archive, GET", req({ host: GH, target: `/${REPO}/archive/main.tar.gz`, body: utf8("x") }), GH, "unclassified", null],
    ] as const
  ).map(([id, what, r, host, reason, sub]) => row(id, `a one-byte body does not forward: ${what}`, [], one(r), [deny(reason, sub, { host, rpc: GATE, ctx: { read: true } })])),
  row("55s", "another repository's read carrying Content-Encoding: gzip", [], one(apiRead({ target: "/repos/other/repo/issues", headers: [GZIP_CE] })), [
    deny("invalid-action", "encoding", { rpc: GATE, ctx: { read: true } }),
  ]),
  row("55t", "codeload with no repository in the bytes", [], one(req({ host: CODELOAD, target: "/other" })), [deny("not-allowlisted", "no-repository", { host: CODELOAD, rpc: GATE, ctx: { read: true } })]),
  row("55u", "uploads is no forward host", [], one(req({ host: UPLOADS, target: "/repos/other/repo/releases/1/assets" })), [deny("not-allowlisted", "outside-allowlist", { host: UPLOADS, rpc: GATE, ctx: { read: true } })]),
  row("55v", "another repository's Git LFS batch POST", [], one(req({ method: "POST", host: GH, target: "/other/repo.git/info/lfs/objects/batch", body: utf8('{"operation":"download","objects":[]}'), headers: [["Content-Type", "application/vnd.git-lfs+json"]] })), [
    deny("not-allowlisted", "outside-allowlist", { host: GH, lfs: true, rpc: GATE }),
  ]),
  row("55w", "flag off: another repository's read is refused, not forwarded", [], one(apiRead({ target: "/repos/other/repo/issues" }), { flag: [FLAG_OFF] }), [deny("flag-off", "off", { rpc: rpc({ flag: 1 }) })]),
  row("55x", "another repository's push discovery with an extra query parameter", [], one(req({ host: GH, target: "/other/repo.git/info/refs?service=git-receive-pack&x=1" })), [
    deny("not-allowlisted", "outside-allowlist", { host: GH, rpc: GATE, ctx: { read: true } }),
  ]),

  // --- PR-3e: /repositories/<id>, the address of page 2 of every list (CTO E8, N7) --------------------------------------------
  row("51a", "own id: GET page 2", [], one(apiRead({ target: `/repositories/${OWN_REPOSITORY_ID}/issues?per_page=100&page=2` })), [readInject()]),
  row("51b", "own id: HEAD", [], one(apiRead({ method: "HEAD", target: `/repositories/${OWN_REPOSITORY_ID}` })), [readInject()]),
  ...(
    [
      ["51c", "another id", `/repositories/${OWN_REPOSITORY_ID}1/issues?page=2`],
      ["51d", "the own id with a leading zero", `/repositories/0${OWN_REPOSITORY_ID}/issues?page=2`],
      ["51e", "an own id's compare naming another repository", `/repositories/${OWN_REPOSITORY_ID}/compare/main...evil:main`],
    ] as const
  ).map(([id, what, target]) => row(id, `forward: ${what}`, ["forward"], one(apiRead({ target })), [forwarded()])),
  row("51f", "own id: PATCH is refused", [], one(restWrite({ method: "PATCH", target: `/repositories/${OWN_REPOSITORY_ID}` })), [deny("not-allowlisted", "no-repository", { rpc: GATE })]),

  // --- PR-3e: `_method` in a key, on a read and on a write (CTO E13; CLO L2) ---------------------------------------------------
  row("52a", "a GET whose value holds an encoded `&_method=`", [], one(apiRead({ target: "/search/code?q=1%26_method=DELETE" })), [deny("invalid-action", "method-override", { ctx: { read: true } })]),
  row("52b", "an own-repository GET whose key holds an encoded `=_method`", [], one(apiRead({ target: `/repos/${REPO}/issues?a%3D_method=DELETE` })), [
    deny("invalid-action", "method-override", { ctx: { read: true } }),
  ]),
  row("52c", "a write with `_method` in a value is refused as before", [], one(restWrite({ target: `${PULLS}?q=payment_method` })), [deny("invalid-action", "method-override")]),
  // --- PR-3e: Git LFS (CTO E9, O3, N2; CLO L4) ---------------------------------------------------------------------------------
  row("53a", "an own repository's Git LFS download batch", [], one(lfsBatch()), [readInject({ upstreamBodySha256: sha256Hex(LFS_BODY) })]),
  row("53b", "an own repository's Git LFS download batch, no .git, mixed case", [], one(lfsBatch({ target: "/Acme/Widgets/info/lfs/objects/batch" })), [readInject({ upstreamBodySha256: sha256Hex(LFS_BODY) })]),
  ...(
    [
      ["53c", "an upload batch", lfsBatch({ body: utf8(LFS_BODY.replace("download", "upload")) }), "unclassified", null],
      ["53d", "a batch with a second `operation`", lfsBatch({ body: utf8(`{"operation":"upload",${LFS_BODY.slice(1)}`) }), "unclassified", null],
      ["53e", "a batch sent as plain JSON", lfsBatch({ headers: [JSON_CT] }), "invalid-action", "content-type"],
      ["53f", "a gzip batch", lfsBatch({ headers: [LFS_CT, GZIP_CE], body: gz(utf8(LFS_BODY)) }), "invalid-action", "encoding"],
      ["53g", "a new lock", lfsBatch({ target: `/${REPO}.git/info/lfs/locks`, body: utf8('{"path":"a.bin"}') }), "unclassified", null],
    ] as const
  ).map(([id, what, r, reason, sub]) => row(id, `Git LFS on an own repository: ${what}`, [], one(r), [deny(reason, sub, { host: GH, lfs: true, rpc: GATE })])),
  // Forwarded, GitHub's 401 makes git-lfs ask again without end (CTO, 2026-12-26).
  row("53h", "an own repository's Git LFS lock list", [], one(req({ host: GH, target: `/${REPO}.git/info/lfs/locks` })), [deny("unclassified", null, { host: GH, lfs: true, rpc: GATE, ctx: { read: true } })]),
  row("53j", "another repository's Git LFS lock list", [], one(req({ host: GH, target: "/other/repo.git/info/lfs/locks?limit=1" })), [
    deny("not-allowlisted", "outside-allowlist", { host: GH, lfs: true, rpc: GATE, ctx: { read: true } }),
  ]),
  // CTO, review of PR #14745: a read with the credential has no body, and what never forwards does not depend on a readable name.
  ...(
    [
      ["54a", "by name", apiRead({ body: utf8("x") }), API],
      ["54b", "by id", apiRead({ target: `/repositories/${OWN_REPOSITORY_ID}/issues`, body: utf8("x") }), API],
      ["54c", "an own archive", req({ host: CODELOAD, target: `/${REPO}/tar.gz/main`, body: utf8("x") }), CODELOAD],
      ["54d", "fetch discovery", req({ host: GH, target: `/${REPO}.git/info/refs?service=git-upload-pack`, body: utf8("x") }), GH],
    ] as const
  ).map(([id, what, r, host]) => row(id, `an own read with a one-byte body gets no credential: ${what}`, [], one(r), [deny("unclassified", null, { host, rpc: GATE, ctx: { read: true } })])),
  row("54e", "push discovery for an owner whose name is escaped", [], one(req({ host: GH, target: "/ac%6de/widgets.git/info/refs?service=git-receive-pack" })), [
    deny("not-allowlisted", "no-repository", { host: GH, rpc: GATE, ctx: { read: true } }),
  ]),
  row("54f", "GraphQL in an escaped spelling, GET", [], one(apiRead({ target: "/%67raphql?query=x" })), [deny("graphql-refused", "graphql-form", { rpc: GATE, ctx: { read: true } })]),
  row("53k", "an own page with `info/lfs` further down its path", ["forward"], one(req({ host: GH, target: `/${REPO}/blob/main/info/lfs/x` })), [forwarded()]),
  // --- The refs a push may never write (#14893, Guard 4). The session's default branch is `trunk`; each push is approved. --------
  ...(
    [
      ["57a", "the default branch", "refs/heads/trunk", "default-branch", false],
      ["57b", "`main`, which is not the default branch", "refs/heads/main", "default-branch", false],
      ["57c", "`master`, which is not the default branch", "refs/heads/master", "default-branch", false],
      ["57d", "a tag", "refs/tags/v1", "ref-outside-heads", false],
      ["57e", "a branch it deletes", PUSH_REF, "delete", true],
    ] as const
  ).map(([id, what, ref, sub, del]) =>
    row(id, `an approved push to ${what}`, [], one(pushReq(refPushBody(ref, del)), { rows: [{ status: "approved", action: refPushAction(ref, del) }] }), [
      deny("invalid-action", sub, { host: GH, kind: "git-push", rpc: GATE, git: { leg: "receive-pack", refs: [ref] } }),
    ]),
  ),
  row("57f", "an approved push to a feature branch, with the default branch unknown", [], one(pushReq(pushBody()), { defaultBranch: null, rows: [{ status: "approved", action: pushAction() }] }), [
    deny("invalid-action", "default-branch-unknown", { host: GH, kind: "git-push", rpc: GATE, git: PUSH_GIT }),
  ]),
  row("57g", "a read with the default branch unknown", [], one(apiRead(), { defaultBranch: null }), [readInject()]),
  row("57h", "an approved push to a branch named `main-menu`", [], one(pushReq(refPushBody("refs/heads/main-menu")), { rows: [{ status: "approved", action: refPushAction("refs/heads/main-menu") }] }), [
    consumedInject(1, refPushAction("refs/heads/main-menu"), refPushBody("refs/heads/main-menu"), "git-push"),
  ]),
  row("53i", "flag off: a Git LFS batch is refused in the LFS client's form", [], one(lfsBatch(), { flag: [FLAG_OFF] }), [deny("flag-off", "off", { host: GH, lfs: true, rpc: rpc({ flag: 1 }) })]),

  // --- GraphQL reads (#14892 PR 4) --------------------------------------------------------------------------------------------
  row("56a", "an own pull request: GitHub gets the core's query, longer than the client's", [], one(graphql(ownPull("number"))), [graphqlRead(OWN_PULL_SENT)]),
  row("56b", "a query padded with blanks: the core's is the shorter one", [], one(graphql(`${" ".repeat(4096)}${ownPull("number")}`)), [graphqlRead(OWN_PULL_SENT)]),
  row("56c", "another repository", [], one(graphql(ownPull("number").replace("widgets", "other"))), [deny("graphql-refused", "graphql-repository", { rpc: GATE })]),
  row("56d", "a search", [], one(graphql('{ search(query: "x", type: ISSUE, first: 1) { issueCount } }')), [deny("graphql-refused", "graphql-search", { rpc: GATE })]),
  row("56e", "project cards", [], one(graphql(ownPull("projectItems(first: 1) { totalCount }"))), [deny("graphql-refused", "graphql-projects", { rpc: GATE })]),
  row("56f", "the flag is off", [], one(graphql(ownPull("number")), { flag: [FLAG_OFF] }), [deny("flag-off", "off", { rpc: rpc({ flag: 1 }) })]),
  row("56g", "the stand-in behind GraphQL escapes, seen only in the core's query", [], one(graphql(`{ repository(owner: "acme", name: "widgets") { pullRequests(first: 1, headRefName: "${escaped(STAND_IN)}") { nodes { number } } } }`)), [
    deny("invalid-action", "placeholder-position", { rpc: GATE }),
  ]),
  row("56h", "identity headers beside a GraphQL read", [], one({ ...graphql(ownPull("number")), headers: [...graphql(ownPull("number")).headers, ["Cookie", "a=b"], ["X-GitHub-OTP", "1"], ["Idempotency-Key", "k"], ["X-Idempotency-Key", "k"], ["Proxy-Authorization", "Basic eA=="]] }), [
    { ...graphqlRead(OWN_PULL_SENT), stripped: ["cookie", "idempotency-key", "proxy-authorization", "x-github-otp", "x-idempotency-key"] },
  ]),
];

export const CASES: readonly ConformanceRow[] = Object.freeze(ROWS);
