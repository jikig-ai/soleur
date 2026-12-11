/**
 * The iron-proxy transform hook, in process (#11637 PR-3b1; CTO F67, F84, F88, F98, F103): a decoded `TransformRequestRequest`
 * in, a `TransformRequestResponse` out. The gRPC server, mTLS, the socket and the router-credential check are PR-3b2's.
 *
 * - `inject` -> CONTINUE. A write (`rest`, `git-push`), and any inject whose `body()` bytes are non-empty (an upload-pack
 *   POST; CTO T1), always carries `modified_request` (review of #13848, CTO R8): the original request minus the headers named
 *   in `stripHeaders` (folded by the core's `normalizeHeaderName`), its body the very bytes `body()` returned, so what is
 *   forwarded is what was hashed, approved and scanned, whatever the carrier re-reads (adapter obligations 2 and 4). A read or
 *   push discovery with an empty body carries one only when such a header is present; otherwise iron-proxy forwards the
 *   original. The credential is iron-proxy's secrets transform's to attach, after this hook and only on CONTINUE; no verdict
 *   carries one (obligation 3).
 * - `deny`, `pending` -> REJECT with the core's reply: status, `content-type`, body (text encoded as UTF-8, a git-protocol
 *   reply's bytes as they are). A git-protocol reply's status is 200 (CTO R1): it is still a refusal, and whatever counts
 *   outcomes reads the verdict's `outcome`, never the status.
 * - `passthrough` -> REJECT with the core's `internalReply({ host, method, requestTarget })`: the router sends only inject-host
 *   tunnels, and tunnel-less requests (F105), to the injector, so a passthrough here means the router and the core disagree,
 *   and the request must not reach the credential stage (F88).
 * - PR-3b2 (CTO 2026-12-11 Q2): an inject whose strip removed a header and left ZERO header values -> REJECT with the core's
 *   internal reply and the fault `header-strip-empty`. iron-proxy keeps the ORIGINAL headers when `modified_request`'s map is
 *   empty (measured, Phase 1.5), so forwarding would put the stripped header back beside the credential; refusing is the only
 *   fail-closed answer (refuses more).
 * - A `decide()` that rejects or throws, or an outcome this adapter does not know -> REJECT with the core's
 *   `internalReply({ host, method, requestTarget })` (F88, F103); the catch also sends the fault `handler-catch` (PR-3b2). The adapter renders no reply of its own: every reply the
 *   client sees is the core's (the fault is carried by reason `internal`, not by the status). The three fields are the raw
 *   wire fields of `msg.request` (`host`, `method`, `url`), read defensively (a non-string is null), never the translated
 *   request: the catch can follow a `fromTransformRequest` throw. On the two git POST legs the core renders its git-protocol
 *   reply (CTO T3), so a fault does not bring back R1's bare 403.
 */
import { internalReply, normalizeHeaderName, type BrokerReply, type CarrierCapabilities, type Interceptor } from "@/server/credential-broker/intercept";

import { fromTransformRequest } from "./translate";
import type { HookFaultOp } from "@/server/egress-chain/protocol";

import { TransformAction, type HeaderValues, type HttpRequest, type TransformRequestRequest, type TransformRequestResponse } from "./types";

/** What iron-proxy vouches for (F84): the CONNECT target, the terminated SNI, and every header value in order. */
export const IRON_PROXY_CAPABILITIES: Readonly<CarrierCapabilities> = Object.freeze({ connect: true, sni: true, duplicateHeaders: true });

/** `msg.request`'s raw host, method and request-target for `internalReply` (CTO T3): each a string as sent, else null. */
function rawRequestFields(msg: TransformRequestRequest): { host: string | null; method: string | null; requestTarget: string | null } {
  const str = (v: unknown): string | null => (typeof v === "string" ? v : null);
  try {
    const r: unknown = msg?.request;
    if (typeof r !== "object" || r === null) return { host: null, method: null, requestTarget: null };
    const { host, method, url } = r as HttpRequest;
    return { host: str(host), method: str(method), requestTarget: str(url) };
  } catch {
    return { host: null, method: null, requestTarget: null };
  }
}

/** The hook's fault notice sink (PR-3b2, CTO G13): an op from the closed set, never error text. Best effort, never throws back. */
export type HookFaultSink = (op: HookFaultOp) => void;

const noFault: HookFaultSink = () => {};

function reject(reply: Readonly<BrokerReply>): TransformRequestResponse {
  return {
    action: TransformAction.TRANSFORM_ACTION_REJECT,
    response: {
      status_code: reply.status,
      headers: { "content-type": { values: [reply.contentType] } },
      body: typeof reply.body === "string" ? new TextEncoder().encode(reply.body) : reply.body,
    },
  };
}

/** The core's internal refusal for `msg`'s raw host, method and target: what the hook answers when it decides nothing itself. */
export function internalRejection(msg: TransformRequestRequest): TransformRequestResponse {
  return reject(internalReply(rawRequestFields(msg)));
}

/**
 * The request minus every header in `strip`, with `body` set to `bytes` (the bytes `body()` returned, never a second read of
 * the wire field, F98); or null when no such header is present and `always` is false (no `modified_request` then); or
 * `"empty"` when a strip removed a header and no header value is left (CTO Q2).
 */
function withoutHeaders(request: HttpRequest, strip: readonly string[], bytes: () => Promise<Uint8Array>, always: boolean): Promise<HttpRequest> | null | "empty" {
  const names = new Set(strip.map(normalizeHeaderName));
  const kept: Record<string, HeaderValues> = {};
  let removed = false;
  let values = 0;
  for (const [name, hv] of Object.entries(request.headers ?? {})) {
    if (names.has(normalizeHeaderName(name))) removed = true;
    else {
      kept[name] = hv;
      values += hv?.values?.length ?? 0;
    }
  }
  if (removed && values === 0) return "empty";
  if (!removed && !always) return null;
  const rest: HttpRequest = {};
  for (const key of Object.keys(request) as Array<keyof HttpRequest>) {
    if (key !== "body" && key !== "headers") Object.assign(rest, { [key]: request[key] });
  }
  return bytes().then((body) => ({ ...rest, headers: kept, body }));
}

export async function handleTransformRequest(interceptor: Pick<Interceptor, "decide">, msg: TransformRequestRequest, fault: HookFaultSink = noFault): Promise<TransformRequestResponse> {
  try {
    const req = fromTransformRequest(msg);
    const verdict = await interceptor.decide(req);
    switch (verdict?.outcome) {
      case "inject": {
        // CTO T1: a write, and any inject whose body() bytes are non-empty (an upload-pack POST), forwards the scanned bytes.
        const always = verdict.class === "rest" || verdict.class === "git-push" || (await req.body()).bytes.length > 0;
        const modified = withoutHeaders(msg.request ?? {}, verdict.stripHeaders ?? [], async () => (await req.body()).bytes, always);
        if (modified === "empty") {
          safeFault(fault, "header-strip-empty");
          return internalRejection(msg);
        }
        return modified === null
          ? { action: TransformAction.TRANSFORM_ACTION_CONTINUE }
          : { action: TransformAction.TRANSFORM_ACTION_CONTINUE, modified_request: await modified };
      }
      case "deny":
      case "pending":
        return reject(verdict.reply);
      default:
        return reject(internalReply(rawRequestFields(msg)));
    }
  } catch {
    // F103 (PR-3b2): the hook has no Sentry (AC-L3); the fault notice crosses the channel and the dispatcher reports it
    // (cq-silent-fallback-must-mirror-to-sentry). No error text crosses: only the op.
    safeFault(fault, "handler-catch");
    return internalRejection(msg);
  }
}

function safeFault(fault: HookFaultSink, op: HookFaultOp): void {
  try {
    fault(op);
  } catch {
    // A failing notice changes no answer.
  }
}
