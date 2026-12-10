/**
 * The credential broker's transport-neutral interceptor (#11637 PR-3b1; CTO F66, F67, F70, F83-F86, F90, F92, F95-F98, F100;
 * ADR-325 Decision 1; plan item 1). One core for every carrier: an adapter turns its carrier's request into an
 * `InterceptedRequest`, `decide()` answers with a `BrokerVerdict`, and the adapter turns that back into its own wire. An
 * adapter imports only this module (F83): the contract types, `VEND_BODY_CAP_BYTES`, `isGithubInjectHost`, `normalizeHost`
 * (the one host normalizer, so a router and the core never disagree) and `internalReply` are re-exported here.
 *
 * The decision order is fixed:
 *   1. Passthrough when none of `host`, `connectTarget`, `sni` is an inject host in any spelling: no flag read, no `body()`
 *      call, no credential. An inject host in a non-canonical spelling is `not-allowlisted` / `host-spelling`.
 *   2. Host binding by the declared capabilities (`invalid-action` / `host-mismatch`).
 *   3. Structural refusals, zero RPCs, after the one `body()` call: a credential stand-in that is not printable ASCII
 *      (`internal` / `stand-in`, before `body()`), over the cap or `complete: false` (`body-too-large`), framing, the
 *      request-target, method overrides, a comma in `Content-Type`, and the session's credential stand-in anywhere but the
 *      single `Authorization` header (`placeholder-position`): the headers, the request-target and the body's raw bytes, never
 *      a decoded gzip body here.
 *   4. The gate: the latch first (a latched session makes no flag or web read), then the flag, web access, the binding.
 *   5. Classification (`classify.ts`), which decodes a gzip upload-pack or push body once. Then, before any approval read and
 *      before any inject (review of #13848, CTO R6; F104 as amended): the stand-in in those decoded bytes is
 *      `placeholder-position`, and any `Content-Encoding` but identity that classify did not decode is `invalid-action` /
 *      `encoding`. Reads and push discovery inject with no approval; a write goes to `decideVend` unchanged ("the only allow is
 *      a consumed approval"); `no-approval` becomes `deps.createVend` and `pending`, unless the create's conflict answers an
 *      APPROVED row (the lookup and the create hashed differently): `approval-unavailable` / `hash-divergence` (CTO R4).
 *
 * The reply: JSON for the API hosts, text for github.com's GET legs and codeload, and a git-protocol reply on the two git POST
 * legs (`git-reply.ts`, CTO R1). A request refused before classification still reads as a push when its route is one
 * (CPO P1's provisional kind). The text is picked by reason, subreason and whether web access was seen on (CPO P1).
 *
 * The latch (F85, F96): only an observed off latches (the gate's flag read, `decideVend`'s `flag-off` / `off`, or web access
 * off); a read failure denies without latching. `decideVend`'s `off` with the flag seen on (always, once the gate passed) is
 * answered `session-restart-required` / `flag-off`, audited once by `decideVend` as `flag-off` / `off` (CTO R7: conformance row
 * 16d, the one row whose verdict reason differs from its audit line's). After every await the latch is re-checked: after the gate's flag and
 * web-access reads (conformance rows 40, 41c), after `decideVend` (before `createVend`, row 41d, and before a write's
 * `inject`: a latch set while a write was consuming returns deny, the approval stays spent and the refusal names it, F21,
 * row 41a) and after `createVend` (row 41e). No await lies between the gate and a read's `inject`, or between the gate and
 * `decideVend`, so neither needs a check of its own.
 *
 * One `decide()` draws at most one `request_id` (`deps.randomId`, lazily: a passthrough draws none), shared with `decideVend`,
 * so every audit line of one request carries the same id. A refusal's subreason is filtered once (`vendSubreason`) and the
 * same value goes in the verdict and on the audit line.
 *
 * No verdict carries a token, a header value to inject or a modified body. Every refusal the core makes is audited exactly
 * once through `deps.audit` with `source: "intercept"`; a refusal `decideVend` made is passed on unchanged (it audited it).
 * The core logs nothing else. Pure apart from its deps: no environment, no I/O, no transport type (Guard 8). It does not
 * import `hash-key.ts`: the action-hash key is the `actionHashKey()` dep.
 */
import { canonicalizeVendAction, isZeroCommitSha } from "@/server/approval/canonical";

import {
  type AuditClass,
  bindHost,
  classifyRequest,
  headerValues,
  normalizeHeaderName,
  STRIPPED_HEADERS,
  structuralRefusal,
  type Classification,
} from "./classify";
import { API_HOST, GITHUB_HOST, matchPolicy, normalizeHost, parseRequestTarget, UPLOADS_HOST } from "./egress-policy";
import { indexPackCommits, packFastForward, walkBudget, type PackCommitIndex, type ServerFastForward } from "./fast-forward";
import { gitRefReason, receivePackReply, uploadPackReply, type PushReplyShape } from "./git-reply";
import type { GithubInjectHost } from "./inject-hosts";
import type {
  BrokerDenyReason,
  BrokerReply,
  BrokerVerdict,
  CarrierCapabilities,
  CreateInterceptor,
  InjectClass,
  InterceptDeps,
  InterceptedRequest,
  InterceptSession,
} from "./intercept-contract";
import type { ReceivePackRequest } from "./receive-pack";
import { vendAgentText, type VendAgentTextContext } from "./vend-agent-text";
import { safeVendFields, VEND_FLAG_SUBREASONS, vendSubreason, type VendReason } from "./vend-audit-keys";
import type { VendCreateOutcome, VendCreateRequest } from "./vend-create";
import { decideVend, isValidVendBinding, type VendRequest } from "./vend-decision";
import { VEND_BODY_CAP_BYTES } from "./vend-limits";

export type {
  BrokerDenyReason,
  BrokerReply,
  BrokerVerdict,
  CarrierCapabilities,
  CreateInterceptor,
  InjectClass,
  InterceptDeps,
  InterceptedBody,
  InterceptedRequest,
  Interceptor,
  InterceptSession,
} from "./intercept-contract";
export { normalizeHost } from "./egress-policy";
export { isGithubInjectHost } from "./inject-hosts";
export { VEND_BODY_CAP_BYTES } from "./vend-limits";

// ---------------------------------------------------------------------------------------------------------------------------
// Replies (AC-B10a)
// ---------------------------------------------------------------------------------------------------------------------------

/** Every refusal and pending reply's HTTP status: the request was not forwarded. */
const REPLY_STATUS = 403;

/** gh talks to the API hosts and reads JSON; git and archive downloads on github.com / codeload read text. */
const isJsonHost = (host: GithubInjectHost | null): boolean => host === API_HOST || host === UPLOADS_HOST;

/** Which git POST leg a request is on (github.com, by route), for the git-protocol reply; null on every other request. */
type GitLeg = "receive-pack" | "upload-pack" | null;

/** What the reply needs of the request: its host, its git leg, and the push the receive-pack parser read (null: not parsed). */
interface ReplyShape {
  replyHost: GithubInjectHost | null;
  gitLeg: GitLeg;
  push: PushReplyShape | null;
}

function renderReply(st: ReplyShape, reason: VendReason, ctx: VendAgentTextContext, approvalId?: string): BrokerReply {
  const message = vendAgentText(reason, ctx);
  // CTO R1: on the git POST legs git shows the agent a protocol reply, never an error body. The verdict is unchanged.
  if (st.gitLeg === "upload-pack") return uploadPackReply(message);
  if (st.gitLeg === "receive-pack") {
    const git = receivePackReply(message, gitRefReason(reason === "pending" || reason === "no-approval" ? "pending" : "deny", reason), st.push);
    if (git !== null) return git;
  }
  const host = st.replyHost;
  if (isJsonHost(host)) {
    return { status: REPLY_STATUS, contentType: "application/json", body: JSON.stringify({ message, reason, ...(approvalId ? { approval_id: approvalId } : {}) }) };
  }
  return { status: REPLY_STATUS, contentType: "text/plain", body: `${message}\n` };
}

/** The canonical inject host a raw carrier name normalizes to, or null. */
const injectHostOf = (raw: string | null | undefined): GithubInjectHost | null => {
  const n = normalizeHost(raw);
  return n.kind === "inject" ? n.host : null;
};

/**
 * The reply an adapter sends when it cannot get a verdict (its `decide()` call rejected, or a passthrough reached a carrier
 * that only injects): `internal`, rendered for the request's host like every other reply (F88).
 */
export function internalReply(host: string): BrokerReply {
  return renderReply({ replyHost: injectHostOf(host), gitLeg: null, push: null }, "internal", {});
}

// ---------------------------------------------------------------------------------------------------------------------------
// Step 3: framing and the credential stand-in
// ---------------------------------------------------------------------------------------------------------------------------

/** Headers a `Connection` list must never name: dropping one hop-by-hop would change how the body or the host is read. */
const FRAMING_HEADERS = new Set(["host", "content-type", "content-encoding", "content-length", "transfer-encoding"]);
const CONTENT_LENGTH = /^(?:0|[1-9][0-9]{0,15})$/;

/**
 * Whether the request's framing is anything but exactly one of: identity with a `Content-Length` equal to the body length (or
 * none, for a carrier that frames by stream end), or `Transfer-Encoding: chunked` alone with no `Content-Length`.
 */
function framingFault(headers: InterceptedRequest["headers"], bodyLength: number): boolean {
  const connection = headerValues(headers, "connection").flatMap((v) => v.split(",").map((t) => t.trim().toLowerCase()));
  if (connection.some((t) => FRAMING_HEADERS.has(t))) return true;
  const te = headerValues(headers, "transfer-encoding");
  const cl = headerValues(headers, "content-length");
  if (te.length > 0) return !(te.length === 1 && te[0].trim().toLowerCase() === "chunked" && cl.length === 0);
  if (cl.length > 1) return true;
  if (cl.length === 1) return !CONTENT_LENGTH.test(cl[0].trim()) || Number(cl[0].trim()) !== bodyLength;
  return false;
}

/**
 * A stand-in the byte scan can vouch for: printable ASCII, no space (review of #13848, CTO R6). On bytes, an ASCII needle
 * matches exactly where its text would (UTF-8 never folds an ASCII byte into another character); any other stand-in is refused
 * `internal` / `stand-in` before `body()`.
 */
const SCANNABLE_STAND_IN = /^[\x21-\x7e]+$/;

/** The stand-in's base64 forms at the three byte alignments (standard and URL alphabets), whatever precedes it. */
function base64Needles(standIn: string): Buffer[] {
  const out: Buffer[] = [];
  for (const skip of [0, 1, 2]) {
    const tail = Buffer.from(standIn.slice(skip), "latin1");
    const full = Math.floor(tail.length / 3) * 4;
    const std = tail.toString("base64").slice(0, full);
    if (std.length >= 8) out.push(Buffer.from(std, "latin1"), Buffer.from(std.replace(/\+/g, "-").replace(/\//g, "_"), "latin1"));
  }
  return out;
}

const hexNibble = (c: number): number => (c >= 0x30 && c <= 0x39 ? c - 0x30 : c >= 0x61 && c <= 0x66 ? c - 0x57 : c >= 0x41 && c <= 0x46 ? c - 0x37 : -1);

/** One byte-level percent-decode round (`+` read as a space): a single loop, no per-escape allocation. Null when nothing changed. */
function percentRound(b: Buffer): Buffer | null {
  const out = Buffer.allocUnsafe(b.length);
  let n = 0;
  let changed = false;
  for (let i = 0; i < b.length; i++) {
    const c = b[i];
    if (c === 0x25 && i + 2 < b.length) {
      const hi = hexNibble(b[i + 1]);
      const lo = hexNibble(b[i + 2]);
      if (hi !== -1 && lo !== -1) {
        out[n++] = hi * 16 + lo;
        i += 2;
        changed = true;
        continue;
      }
    }
    if (c === 0x2b) changed = true;
    out[n++] = c === 0x2b ? 0x20 : c;
  }
  return changed ? out.subarray(0, n) : null;
}

/** ASCII letters folded to lowercase, byte for byte; every other byte as it is. */
function foldAscii(b: Buffer): Buffer {
  const out = Buffer.allocUnsafe(b.length);
  for (let i = 0; i < b.length; i++) out[i] = b[i] >= 0x41 && b[i] <= 0x5a ? b[i] | 0x20 : b[i];
  return out;
}

/**
 * The stand-in in `bytes`: raw and percent-decoded until stable (at most 4 rounds, so a double encoding is found too; bytes
 * with no `%` and no `+` are their only form), ASCII case-folded, and as base64 at the three alignments (which covers the
 * Basic form `user:<stand-in>`). All on bytes (review of #13848, perf P2, CTO R6).
 */
function makeStandInScan(standIn: string): (bytes: Uint8Array) => boolean {
  const needle = Buffer.from(standIn.toLowerCase(), "latin1");
  const b64 = base64Needles(standIn);
  return (bytes) => {
    let cur: Buffer | null = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    for (let round = 0; cur !== null && round <= 4; round++) {
      const form: Buffer = cur;
      if (foldAscii(form).includes(needle) || b64.some((n) => form.includes(n))) return true;
      cur = form.includes(0x25) || form.includes(0x2b) ? percentRound(form) : null;
    }
    return false;
  };
}

/**
 * F95: the stand-in anywhere but the single `Authorization` header. Searched at step 3: every other header (name and value),
 * every `Authorization` header when there is more than one, the request-target and the body's raw bytes. A gzip body's
 * decoded bytes are searched after classification (CTO R6), never inflated here.
 */
function standInMisplaced(req: InterceptedRequest, body: Uint8Array, found: (bytes: Uint8Array) => boolean): boolean {
  const auth = req.headers.filter(([n]) => normalizeHeaderName(n) === "authorization").length;
  for (const [n, v] of req.headers) {
    if (auth === 1 && normalizeHeaderName(n) === "authorization") continue;
    if (found(Buffer.from(`${n}: ${v}`, "utf8"))) return true;
  }
  return found(Buffer.from(req.requestTarget, "utf8")) || found(body);
}

/** No `Content-Encoding`, or exactly one `identity`: the only bodies classify reads as they are. */
function isIdentityEncoded(headers: InterceptedRequest["headers"]): boolean {
  const ce = headerValues(headers, "content-encoding");
  return ce.length === 0 || (ce.length === 1 && ce[0] === "identity");
}

/** The parsed push as the git reply needs it: the capabilities and the ref names, in the order sent. */
const pushReplyShape = (push: ReceivePackRequest): PushReplyShape => ({ capabilities: push.capabilities, refs: push.updates.map((u) => u.ref) });

// ---------------------------------------------------------------------------------------------------------------------------
// The interceptor
// ---------------------------------------------------------------------------------------------------------------------------

type Latch = "flag-off" | "web-off";

/** Server-side fast_forward results kept for a retry (AC-B21); bounded so one session cannot grow it without end. */
const FF_CACHE_MAX = 4096;
const FLAG_SUBREASONS = new Set<string>(VEND_FLAG_SUBREASONS);

/** What one `decide()` knows about its request so far: for the reply, the agent text and the audit line. */
interface RequestState extends ReplyShape {
  method: string;
  cls: AuditClass;
  /** The route is a push's (the receive-pack POST or its advertisement): the text reads as a push before classification (CPO P1). */
  pushRoute: boolean;
  /** The request's one `request_id`, drawn the first time an audit line needs it (review of #13848, obs P2-2). */
  requestId: () => string;
}

export const createInterceptor: CreateInterceptor = (deps: InterceptDeps, session: InterceptSession, carrier: CarrierCapabilities) => {
  // Read once: the session and the carrier's declaration are fixed for the interceptor's lifetime.
  const capabilities: CarrierCapabilities = { connect: carrier.connect === true, sni: carrier.sni === true, duplicateHeaders: carrier.duplicateHeaders === true };
  const repositories = Object.freeze([...session.repositories]);
  const standIn = typeof session.credentialStandIn === "string" ? session.credentialStandIn : null;
  const standInScan = standIn !== null && SCANNABLE_STAND_IN.test(standIn) ? makeStandInScan(standIn) : null;
  let latch: Latch | null = null;
  let flagSeenOn = false;
  /** Web access was read on at least once in this session (CPO P1: the web-off text says "off", not "changed", until then). */
  let webSeenOn = false;
  const ffCache = new Map<string, ServerFastForward>();

  const textCtx = (st: RequestState, extra: VendAgentTextContext = {}): VendAgentTextContext => ({
    kind: st.cls === "git-push" || st.cls === "push-discovery" || (st.cls === "unknown" && st.pushRoute) ? "git-push" : "rest",
    ...extra,
  });

  /**
   * The core's own refusal: audited exactly once (source `intercept`), with its rendered reply. The subreason is filtered once
   * and that one value goes in the verdict and on the line (review of #13848, obs P2-3). `approvalId` names an approval this
   * request already spent (the latch after a consume, F21).
   */
  const refuse = (st: RequestState, reason: BrokerDenyReason, subreason?: string, extra?: VendAgentTextContext, approvalId?: string): BrokerVerdict => {
    const sub = subreason ? vendSubreason(subreason) : undefined;
    try {
      const fields = safeVendFields({
        session: session.binding.sessionId,
        request_id: st.requestId(),
        source: "intercept",
        host: st.replyHost ?? "other",
        method: st.method,
        class: st.cls,
        ...(sub ? { subreason: sub } : {}),
        ...(approvalId ? { approval_id: approvalId } : {}),
      });
      deps.audit.refused({ ...fields, reason });
    } catch {
      // A failing sink must not change the answer.
    }
    return { outcome: "deny", reason, ...(sub ? { subreason: sub } : {}), reply: renderReply(st, reason, textCtx(st, { ...(sub ? { subreason: sub } : {}), ...extra })) };
  };
  /** A refusal `decideVend` made and audited: passed on with the subreason its audit line kept, and its reply. */
  const passOn = (st: RequestState, reason: BrokerDenyReason, subreason?: string, extra?: VendAgentTextContext): BrokerVerdict => {
    const sub = subreason ? vendSubreason(subreason) : undefined;
    return { outcome: "deny", reason, ...(sub ? { subreason: sub } : {}), reply: renderReply(st, reason, textCtx(st, { ...(sub ? { subreason: sub } : {}), ...extra })) };
  };
  const latched = (st: RequestState, l: Latch, approvalId?: string): BrokerVerdict =>
    refuse(st, "session-restart-required", l, l === "web-off" ? { webAccessSeenOn: webSeenOn } : undefined, approvalId);
  const pending = (st: RequestState, reason: "no-approval" | "pending", approvalId: string, extra?: VendAgentTextContext): BrokerVerdict => ({
    outcome: "pending",
    reason,
    approvalId,
    reply: renderReply(st, reason, textCtx(st, extra), approvalId),
  });
  const inject = (cls: InjectClass, approvalId: string | null): BrokerVerdict => ({ outcome: "inject", class: cls, approvalId, stripHeaders: STRIPPED_HEADERS });

  /** Step 4. Null when the request may go on to classification. */
  async function gate(st: RequestState): Promise<BrokerVerdict | null> {
    if (latch) return latched(st, latch);
    let flag: Awaited<ReturnType<InterceptDeps["readFlag"]>>;
    try {
      flag = await deps.readFlag({ workspaceId: session.binding.workspaceId });
    } catch {
      return refuse(st, "flag-off", "read-failed");
    }
    if (latch) return latched(st, latch);
    if (flag?.on !== true) {
      const sub = (flag as { subreason?: unknown } | null)?.subreason;
      if (sub === "off") {
        latch = "flag-off";
        return flagSeenOn ? latched(st, latch) : refuse(st, "flag-off", "off");
      }
      return refuse(st, "flag-off", typeof sub === "string" && FLAG_SUBREASONS.has(sub) ? sub : "read-failed");
    }
    flagSeenOn = true;
    let web: unknown;
    try {
      web = await deps.readWebAccess();
    } catch {
      web = undefined;
    }
    if (latch) return latched(st, latch);
    if (web === false) {
      latch = "web-off";
      return latched(st, latch);
    }
    if (web !== true) return refuse(st, "approval-unavailable", "web-read-failed");
    webSeenOn = true;
    if (!isValidVendBinding(session.binding)) return refuse(st, "binding-invalid");
    return null;
  }

  /**
   * The canonical fields of a push: the parsed command section, with `fast_forward` computed from the pack (F86). Every walk
   * of the push spends one parent-edge budget (review of #13848, perf P1). A computed value is cached (AC-B21) only once the
   * push is a canonical action: a push `decideVend` will refuse as invalid pins nothing (userimpact F-UI-4).
   */
  function pushFields(host: GithubInjectHost, repository: string, push: ReceivePackRequest): Record<string, unknown> {
    let index: PackCommitIndex | null | undefined;
    const budget = walkBudget();
    const computed: Array<[string, ServerFastForward]> = [];
    const updates = push.updates.map((u) => {
      if (isZeroCommitSha(u.old) || isZeroCommitSha(u.new)) return { ref: u.ref, old: u.old, new: u.new };
      const key = `${repository}\0${u.old}\0${u.new}`;
      let ff = ffCache.get(key);
      if (ff === undefined) {
        if (index === undefined) index = indexPackCommits(push.pack, push.objectFormat);
        ff = packFastForward(index, u.old, u.new, {}, budget);
        computed.push([key, ff]);
      }
      return { ref: u.ref, old: u.old, new: u.new, fast_forward: ff };
    });
    const fields = { repository, updates, capabilities: [...push.capabilities], push_options: [...push.pushOptions] };
    try {
      canonicalizeVendAction("git-push", host, fields);
      for (const [key, ff] of computed) if (ffCache.size < FF_CACHE_MAX) ffCache.set(key, ff);
    } catch {
      // Not a canonical push: decideVend refuses it, and nothing is pinned.
    }
    return fields;
  }

  /** Step 5 for a write: `decideVend` unchanged, then the create or the pending row. */
  async function write(st: RequestState, host: GithubInjectHost, c: Extract<Classification, { outcome: "write" }>): Promise<BrokerVerdict> {
    const fields = c.class === "rest" ? { ...c.fields } : pushFields(host, c.repository, c.push);
    const request: VendRequest = { host, method: st.method, kind: c.class, fields };
    const create: VendCreateRequest = c.class === "rest" ? { kind: "rest", host, fields, bodyBytes: c.bodyBytes } : { kind: "git-push", host, fields };
    // No await since the gate's last latch check: decideVend starts on the gate's answer. Its lines carry this request's id.
    const d = await decideVend({ ...deps, randomId: st.requestId }, session.binding, request);
    if (d.allow) {
      // F96, F21: a latch set while this write was consuming refuses it; the approval stays spent, and the refusal names it.
      if (latch) return latched(st, latch, d.approvalId);
      return inject(c.class, d.approvalId);
    }
    if (d.reason === "flag-off" && d.subreason === "off") {
      // CTO R7: an observed off latches. The gate saw the flag on, so the session's settings changed: answered
      // session-restart-required like every other latched path, with no line of its own (decideVend audited flag-off / off).
      latch ??= "flag-off";
      if (flagSeenOn) return passOn(st, "session-restart-required", latch, latch === "web-off" ? { webAccessSeenOn: webSeenOn } : undefined);
    }
    if (d.reason === "pending") {
      if (typeof d.approvalId !== "string") return refuse(st, "internal", "pending-no-id");
      return pending(st, "pending", d.approvalId);
    }
    if (d.reason !== "no-approval") return passOn(st, d.reason, d.subreason);
    if (latch) return latched(st, latch);
    let out: VendCreateOutcome;
    try {
      out = await deps.createVend(create);
    } catch {
      return refuse(st, "approval-unavailable", "rpc_error");
    }
    if (latch) return latched(st, latch);
    if (out?.ok === true) {
      if (typeof out.approvalId !== "string") return refuse(st, "internal", "create-outcome");
      // CTO R4: the lookup found no row, yet the create's conflict answers an APPROVED one for the same action: the two hashed
      // differently. Refused, naming the row: never pending (the Owner already decided), never consumed, never an allow.
      if (out.created === false && out.status === "approved") return refuse(st, "approval-unavailable", "hash-divergence", undefined, out.approvalId);
      return pending(st, "no-approval", out.approvalId, { afterUsedApproval: out.afterUsedApproval === true });
    }
    switch (out?.reason) {
      case "cap":
        return refuse(st, "cap", undefined, { capScope: out.capScope });
      case "denied-recently":
        return refuse(st, "denied-recently", undefined, out.liftsAt ? { liftsAt: out.liftsAt } : {});
      case "binding-invalid":
      case "invalid-action":
      case "body-too-large":
      case "approval-unavailable":
        return refuse(st, out.reason, out.subreason);
      default:
        return refuse(st, "internal", "create-outcome");
    }
  }

  async function run(req: InterceptedRequest, st: RequestState): Promise<BrokerVerdict> {
    // Steps 1-2.
    const bound = bindHost(req, capabilities);
    if (bound.kind === "passthrough") return { outcome: "passthrough" };
    if (bound.kind === "deny") {
      st.replyHost = injectHostOf(req.host);
      return refuse(st, bound.reason, bound.subreason);
    }
    const host = bound.host;
    st.replyHost = host;
    // The route, read from the request-target alone: which git POST leg gets a git-protocol reply (CTO R1), and whether the
    // request reads as a push before it is classified (CPO P1). Classification reads the target again and decides.
    const target = parseRequestTarget(req.requestTarget);
    const route = target === null ? null : matchPolicy(host, st.method, target).route;
    st.gitLeg = host === GITHUB_HOST && (route === "receive-pack" || route === "upload-pack") ? route : null;
    st.pushRoute = route === "receive-pack" || route === "receive-pack-advert";

    // Step 3: a stand-in the byte scan cannot vouch for refuses before body() (CTO R6).
    if (standIn !== null && standInScan === null) return refuse(st, "internal", "stand-in");
    // The one body() call (memoized by the adapter, F98), then the structural refusals. Zero RPCs.
    const body = await req.body();
    if (!(body?.bytes instanceof Uint8Array) || typeof body.complete !== "boolean") return refuse(st, "internal", "body-shape");
    if (body.complete !== true || body.bytes.length > VEND_BODY_CAP_BYTES) return refuse(st, "body-too-large");
    const bytes = new Uint8Array(body.bytes);
    if (framingFault(req.headers, bytes.length)) return refuse(st, "invalid-action", "framing");
    const structural = structuralRefusal(req);
    if (structural) return refuse(st, structural.reason, structural.subreason);
    if (standInScan !== null && standInMisplaced(req, bytes, standInScan)) return refuse(st, "invalid-action", "placeholder-position");

    // Step 4.
    const gated = await gate(st);
    if (gated) return gated;

    // Step 5.
    const c = classifyRequest({ method: st.method, host, requestTarget: req.requestTarget, headers: req.headers, body: bytes }, repositories);
    st.cls = c.class;
    if (c.outcome === "deny") {
      if (c.push) st.push = pushReplyShape(c.push);
      return refuse(st, c.reason, c.subreason);
    }
    if (c.outcome === "write" && c.class === "git-push") st.push = pushReplyShape(c.push);
    // CTO R6, F104 as amended: before any approval read and any inject. The decoded gzip body is the bytes classify decoded
    // (inflated once); a body in any other encoding classify did not decode never reaches an inject or a write.
    const decoded = c.outcome === "write" && c.class === "rest" ? undefined : c.decoded;
    if (decoded === undefined && !isIdentityEncoded(req.headers)) return refuse(st, "invalid-action", "encoding");
    if (decoded !== undefined && standInScan !== null && standInScan(decoded)) return refuse(st, "invalid-action", "placeholder-position");
    // No await since the gate's last latch check: a read or push discovery injects on the gate's answer.
    if (c.outcome === "inject") return inject(c.class, null);
    return write(st, host, c);
  }

  return {
    async decide(req: InterceptedRequest): Promise<BrokerVerdict> {
      let requestId: string | undefined;
      const st: RequestState = {
        method: typeof req?.method === "string" ? req.method : "",
        replyHost: null,
        gitLeg: null,
        push: null,
        pushRoute: false,
        cls: "unknown",
        requestId: () => (requestId ??= deps.randomId()),
      };
      try {
        return await run(req, st);
      } catch {
        // Anything unexpected refuses; the error's text (a path, a header) never leaves.
        return refuse(st, "internal", "exception");
      }
    },
  };
};
