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
 *   3. Structural refusals, zero RPCs, after the one `body()` call: over the cap or `complete: false` (`body-too-large`),
 *      framing, the request-target, method overrides, a comma in `Content-Type`, and the session's credential stand-in
 *      anywhere but the single `Authorization` header (`placeholder-position`).
 *   4. The gate: the latch first (a latched session makes no flag or web read), then the flag, web access, the binding.
 *   5. Classification (`classify.ts`); reads and push discovery inject with no approval; a write goes to `decideVend`
 *      unchanged ("the only allow is a consumed approval"); `no-approval` becomes `deps.createVend` and `pending`.
 *
 * The latch (F85, F96): only an observed off latches (the gate's flag read, `decideVend`'s `flag-off` / `off`, or web access
 * off); a read failure denies without latching. After every await the latch is re-checked before `decideVend`, before
 * `createVend` and before an `inject` is returned: a latch set while a write was consuming returns deny, and the approval
 * stays spent (F21).
 *
 * No verdict carries a token, a header value to inject or a modified body. Every refusal the core makes is audited exactly
 * once through `deps.audit` with `source: "intercept"`; a refusal `decideVend` made is passed on unchanged (it audited it).
 * The core logs nothing else. Pure apart from its deps: no environment, no I/O, no transport type (Guard 8). It does not
 * import `hash-key.ts`: the action-hash key is the `actionHashKey()` dep.
 */
import { isUuid } from "@/lib/is-uuid";

import { bindHost, classifyRequest, decodeGzipMember, headerValues, normalizeHeaderName, STRIPPED_HEADERS, structuralRefusal, type Classification } from "./classify";
import { API_HOST, decodePercent, normalizeHost, UPLOADS_HOST } from "./egress-policy";
import { indexPackCommits, packFastForward, type PackCommitIndex, type ServerFastForward } from "./fast-forward";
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
import { safeVendFields, VEND_FLAG_SUBREASONS, type VendReason } from "./vend-audit-keys";
import type { VendCreateOutcome, VendCreateRequest } from "./vend-create";
import { decideVend, type VendRequest } from "./vend-decision";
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

function renderReply(host: GithubInjectHost | null, reason: VendReason, ctx: VendAgentTextContext, approvalId?: string): BrokerReply {
  const message = vendAgentText(reason, ctx);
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
  return renderReply(injectHostOf(host), "internal", {});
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

/** The stand-in's base64 forms at the three byte alignments (standard and URL alphabets), whatever precedes it. */
function base64Needles(standIn: string): string[] {
  const out: string[] = [];
  for (const skip of [0, 1, 2]) {
    const tail = Buffer.from(standIn.slice(skip), "latin1");
    const full = Math.floor(tail.length / 3) * 4;
    const std = tail.toString("base64").slice(0, full);
    if (std.length >= 8) out.push(std, std.replace(/\+/g, "-").replace(/\//g, "_"));
  }
  return out;
}

/** Percent-decoded until stable (at most 4 rounds), so a double encoding is found too. */
function percentForms(s: string): string[] {
  const forms = [s];
  let cur = s;
  for (let i = 0; i < 4; i++) {
    const next = decodePercent(cur.replace(/\+/g, " "));
    if (next === cur) break;
    forms.push(next);
    cur = next;
  }
  return forms;
}

function makeStandInScan(standIn: string): (text: string) => boolean {
  const raw = standIn.toLowerCase();
  const b64 = base64Needles(standIn);
  return (text) => percentForms(text).some((t) => t.toLowerCase().includes(raw) || b64.some((n) => t.includes(n)));
}

/**
 * F95: the stand-in anywhere but the single `Authorization` header. Searched: every other header (name and value), every
 * `Authorization` header when there is more than one, the request-target, the body (and its decoded gzip member), each raw,
 * percent-decoded and as base64 at the three alignments (which covers the Basic form `user:<stand-in>`).
 */
function standInMisplaced(req: InterceptedRequest, body: Uint8Array, standIn: string): boolean {
  if (standIn === "") return false;
  const found = makeStandInScan(standIn);
  const auth = req.headers.filter(([n]) => normalizeHeaderName(n) === "authorization").length;
  for (const [n, v] of req.headers) {
    if (auth === 1 && normalizeHeaderName(n) === "authorization") continue;
    if (found(`${n}: ${v}`)) return true;
  }
  if (found(req.requestTarget)) return true;
  if (found(Buffer.from(body.buffer, body.byteOffset, body.byteLength).toString("latin1"))) return true;
  const encodings = headerValues(req.headers, "content-encoding");
  if (encodings.length === 1 && encodings[0].trim().toLowerCase() === "gzip") {
    const d = decodeGzipMember(body, VEND_BODY_CAP_BYTES);
    if (d.ok && found(Buffer.from(d.bytes.buffer, d.bytes.byteOffset, d.bytes.byteLength).toString("latin1"))) return true;
  }
  return false;
}

// ---------------------------------------------------------------------------------------------------------------------------
// The interceptor
// ---------------------------------------------------------------------------------------------------------------------------

type Latch = "flag-off" | "web-off";
type AuditClass = "read" | "push-discovery" | "git-push" | "rest" | "graphql" | "unknown";

/** Server-side fast_forward results kept for a retry (AC-B21); bounded so one session cannot grow it without end. */
const FF_CACHE_MAX = 4096;
const FLAG_SUBREASONS = new Set<string>(VEND_FLAG_SUBREASONS);
const isZeroOid = (oid: string): boolean => /^0+$/.test(oid);
const bindingValid = (s: InterceptSession): boolean => {
  const b = s.binding;
  return [b.sessionId, b.workspaceId, b.conversationId, b.requesterUserId].every(isUuid);
};

/** What one `decide()` knows about its request so far: for the reply, the agent text and the audit line. */
interface RequestState {
  method: string;
  replyHost: GithubInjectHost | null;
  cls: AuditClass;
}

export const createInterceptor: CreateInterceptor = (deps: InterceptDeps, session: InterceptSession, carrier: CarrierCapabilities) => {
  // Read once: the session and the carrier's declaration are fixed for the interceptor's lifetime.
  const capabilities: CarrierCapabilities = { connect: carrier.connect === true, sni: carrier.sni === true, duplicateHeaders: carrier.duplicateHeaders === true };
  const repositories = Object.freeze([...session.repositories]);
  const standIn = typeof session.credentialStandIn === "string" ? session.credentialStandIn : null;
  let latch: Latch | null = null;
  let flagSeenOn = false;
  const ffCache = new Map<string, ServerFastForward>();

  const textCtx = (st: RequestState, extra: VendAgentTextContext = {}): VendAgentTextContext => ({
    kind: st.cls === "git-push" || st.cls === "push-discovery" ? "git-push" : "rest",
    ...extra,
  });

  /** The core's own refusal: audited exactly once (source `intercept`), with its rendered reply. */
  const refuse = (st: RequestState, reason: BrokerDenyReason, subreason?: string, extra?: VendAgentTextContext): BrokerVerdict => {
    try {
      const fields = safeVendFields({
        session: session.binding.sessionId,
        request_id: deps.randomId(),
        source: "intercept",
        host: st.replyHost ?? "other",
        method: st.method,
        class: st.cls,
        ...(subreason ? { subreason } : {}),
      });
      deps.audit.refused({ ...fields, reason });
    } catch {
      // A failing sink must not change the answer.
    }
    return { outcome: "deny", reason, ...(subreason ? { subreason } : {}), reply: renderReply(st.replyHost, reason, textCtx(st, extra)) };
  };
  /** A refusal `decideVend` made and audited: passed on unchanged, with its reply. */
  const passOn = (st: RequestState, reason: BrokerDenyReason, subreason?: string): BrokerVerdict => ({
    outcome: "deny",
    reason,
    ...(subreason ? { subreason } : {}),
    reply: renderReply(st.replyHost, reason, textCtx(st)),
  });
  const latched = (st: RequestState, l: Latch): BrokerVerdict => refuse(st, "session-restart-required", l);
  const pending = (st: RequestState, reason: "no-approval" | "pending", approvalId: string, extra?: VendAgentTextContext): BrokerVerdict => ({
    outcome: "pending",
    reason,
    approvalId,
    reply: renderReply(st.replyHost, reason, textCtx(st, extra), approvalId),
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
    if (!bindingValid(session)) return refuse(st, "binding-invalid");
    return null;
  }

  /** The canonical fields of a push: the parsed command section, with `fast_forward` computed from the pack (F86). */
  function pushFields(repository: string, push: ReceivePackRequest): Record<string, unknown> {
    let index: PackCommitIndex | null | undefined;
    const updates = push.updates.map((u) => {
      if (isZeroOid(u.old) || isZeroOid(u.new)) return { ref: u.ref, old: u.old, new: u.new };
      const key = `${repository}\0${u.old}\0${u.new}`;
      let ff = ffCache.get(key);
      if (ff === undefined) {
        if (index === undefined) index = indexPackCommits(push.pack, push.objectFormat);
        ff = packFastForward(index, u.old, u.new);
        if (ffCache.size < FF_CACHE_MAX) ffCache.set(key, ff);
      }
      return { ref: u.ref, old: u.old, new: u.new, fast_forward: ff };
    });
    return { repository, updates, capabilities: [...push.capabilities], push_options: [...push.pushOptions] };
  }

  /** Step 5 for a write: `decideVend` unchanged, then the create or the pending row. */
  async function write(st: RequestState, host: GithubInjectHost, c: Extract<Classification, { outcome: "write" }>): Promise<BrokerVerdict> {
    const fields = c.class === "rest" ? { ...c.fields } : pushFields(c.repository, c.push);
    const request: VendRequest = { host, method: st.method, kind: c.class, fields };
    const create: VendCreateRequest = c.class === "rest" ? { kind: "rest", host, fields, bodyBytes: c.bodyBytes } : { kind: "git-push", host, fields };
    if (latch) return latched(st, latch);
    const d = await decideVend(deps, session.binding, request);
    if (d.allow) {
      // F96, F21: a latch set while this write was consuming refuses it; the approval stays spent.
      if (latch) return latched(st, latch);
      return inject(c.class, d.approvalId);
    }
    if (d.reason === "flag-off" && d.subreason === "off") latch ??= "flag-off";
    if (d.reason === "pending") {
      if (typeof d.approvalId !== "string") return refuse(st, "internal");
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
    if (out?.ok === true) return pending(st, "no-approval", out.approvalId, { afterUsedApproval: out.afterUsedApproval === true });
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
        return refuse(st, "internal");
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

    // Step 3: the one body() call (memoized by the adapter, F98), then the structural refusals. Zero RPCs.
    const body = await req.body();
    if (!(body?.bytes instanceof Uint8Array) || typeof body.complete !== "boolean") return refuse(st, "internal");
    if (body.complete !== true || body.bytes.length > VEND_BODY_CAP_BYTES) return refuse(st, "body-too-large");
    const bytes = new Uint8Array(body.bytes);
    if (framingFault(req.headers, bytes.length)) return refuse(st, "invalid-action", "framing");
    const structural = structuralRefusal(req);
    if (structural) return refuse(st, structural.reason, structural.subreason);
    if (standIn !== null && standInMisplaced(req, bytes, standIn)) return refuse(st, "invalid-action", "placeholder-position");

    // Step 4.
    const gated = await gate(st);
    if (gated) return gated;

    // Step 5.
    const c = classifyRequest({ method: st.method, host, requestTarget: req.requestTarget, headers: req.headers, body: bytes }, repositories);
    st.cls = c.class;
    if (c.outcome === "deny") return refuse(st, c.reason, c.subreason);
    if (c.outcome === "inject") {
      if (latch) return latched(st, latch);
      return inject(c.class, null);
    }
    return write(st, host, c);
  }

  return {
    async decide(req: InterceptedRequest): Promise<BrokerVerdict> {
      const st: RequestState = { method: typeof req?.method === "string" ? req.method : "", replyHost: null, cls: "unknown" };
      try {
        return await run(req, st);
      } catch {
        // Anything unexpected refuses; the error's text (a path, a header) never leaves.
        return refuse(st, "internal");
      }
    },
  };
};
