/**
 * The iron-proxy transform hook, in process (#11637 PR-3b1; CTO F67, F84, F88, F98, F103): a decoded `TransformRequestRequest`
 * in, a `TransformRequestResponse` out. The gRPC server, mTLS, the socket and the router-credential check are PR-3b2's.
 *
 * - `inject` -> CONTINUE, always with `modified_request` (PR-3e, CTO E6, E7). iron-proxy's secrets stage swaps the session's
 *   stand-in for the token wherever a matching `Authorization` holds it, so writing the stand-in IS attaching the credential,
 *   and this arm is the only place that does it. The request loses the client's own `Authorization` (every spelling) and the
 *   headers in `stripHeaders`, and gets one `Authorization` built from hook state, never from the request. Its target is
 *   `repositoryCaseTarget`, the one spelling the path rules match. Its body is the very bytes `body()` returned, so what is
 *   forwarded is what was hashed, approved and scanned (obligations 2 and 4). For class `graphql` it is the verdict's body
 *   (#14892), which also goes back beside the reply so that `guardRequestReply` can compare the two. An empty one is refused:
 *   iron-proxy would keep the client's.
 * - `forward` -> CONTINUE with `modified_request` (PR-3e, CTO E4): the headers in `stripHeaders` removed, nothing added, target
 *   and body as sent. A request left without any header value is refused (`header-strip-empty`): the injector would keep its own
 *   copy of the headers.
 * - `deny`, `pending` -> REJECT with the core's reply: status, `content-type`, body (text encoded as UTF-8, a git-protocol
 *   reply's bytes as they are). A git-protocol reply's status is 200 (CTO R1): it is still a refusal, and whatever counts
 *   outcomes reads the verdict's `outcome`, never the status.
 * - `passthrough` -> REJECT with the core's `internalReply({ host, method, requestTarget })`: the router sends only inject-host
 *   tunnels, and tunnel-less requests (F105), to the injector, so a passthrough here means the router and the core disagree,
 *   and the request must not reach the credential stage (F88). This, an unknown outcome and an `inject` for a host that is
 *   not bound send the fault `reply-guard`.
 * - A `decide()` that rejects or throws, or an outcome this adapter does not know -> REJECT with the core's
 *   `internalReply({ host, method, requestTarget })` (F88, F103); the catch also sends the fault `handler-catch` (PR-3b2). The adapter renders no reply of its own: every reply the
 *   client sees is the core's (the fault is carried by reason `internal`, not by the status). The three fields are the raw
 *   wire fields of `msg.request` (`host`, `method`, `url`), read defensively (a non-string is null), never the translated
 *   request: the catch can follow a `fromTransformRequest` throw. On the two git POST legs the core renders its git-protocol
 *   reply (CTO T3), so a fault does not bring back R1's bare 403.
 */
import {
  GITHUB_HOST,
  internalReply,
  normalizeHeaderName,
  normalizeHost,
  repositoryCaseTarget,
  type BrokerReply,
  type CarrierCapabilities,
  type Interceptor,
} from "@/server/credential-broker/intercept";
import type { HookFaultOp } from "@/server/egress-chain/protocol";

import { fromTransformRequest } from "./translate";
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

/** Reports `op`, then answers the core's internal refusal. A failing notice changes no answer. */
export function rejectWithFault(msg: TransformRequestRequest, fault: HookFaultSink, op: HookFaultOp): TransformRequestResponse {
  try {
    fault(op);
  } catch {
    // The refusal below stands.
  }
  return internalRejection(msg);
}

/** The answer, and for a GraphQL read that goes on the body its verdict had (#14892); null for every other answer. */
export interface HandledRequest {
  res: TransformRequestResponse;
  graphqlBody: Uint8Array | null;
}

const answered = (res: TransformRequestResponse): HandledRequest => ({ res, graphqlBody: null });

/** The header the secrets stage reads. Its rule matches Go's canonical key, so the case is part of the contract. */
const AUTHORIZATION = "Authorization";

/** Whether a header map holds a value: iron-proxy keeps its own headers when the one it gets back holds none (CTO Q2). */
export const carriesHeaders = (headers: HttpRequest["headers"] | undefined): boolean => Object.values(headers ?? {}).some((h) => (h?.values?.length ?? 0) > 0);

/** The stand-in in the form each host takes a token in: git's smart HTTP reads Basic, the API and archive hosts `token`. */
function standInAuthorization(host: string, standIn: string): string {
  return host === GITHUB_HOST ? `Basic ${Buffer.from(`x-access-token:${standIn}`, "utf8").toString("base64")}` : `token ${standIn}`;
}

/** `headers` minus every header whose folded name is in `strip`. */
function withoutHeaders(headers: HttpRequest["headers"], strip: readonly string[]): Record<string, HeaderValues> {
  const names = new Set(strip.map(normalizeHeaderName));
  return Object.fromEntries(Object.entries(headers ?? {}).filter(([name]) => !names.has(normalizeHeaderName(name))));
}

/** The request as it goes on: every field but these three as iron-proxy sent it, and `body` never re-read from the wire (F98). */
function rewritten(request: HttpRequest, change: Required<Pick<HttpRequest, "url" | "headers" | "body">>): HttpRequest {
  const rest: HttpRequest = {};
  for (const key of Object.keys(request) as Array<keyof HttpRequest>) {
    if (key !== "url" && key !== "headers" && key !== "body") Object.assign(rest, { [key]: request[key] });
  }
  return { ...rest, ...change };
}

/**
 * Decides one request and turns the verdict into iron-proxy's answer (the module comment lists every case).
 *
 * @param interceptor - the session's core
 * @param msg - the decoded gRPC message
 * @param credentialStandIn - the session's stand-in, from hook state (validated by the handshake schema)
 * @param fault - where a fault op goes
 */
export async function handleTransformRequest(
  interceptor: Pick<Interceptor, "decide">,
  msg: TransformRequestRequest,
  credentialStandIn: string,
  fault: HookFaultSink = noFault,
): Promise<HandledRequest> {
  try {
    const req = fromTransformRequest(msg);
    const verdict = await interceptor.decide(req);
    switch (verdict?.outcome) {
      case "inject": {
        const bound = normalizeHost(req.host);
        // The core injects on a bound inject host only; this keeps the stand-in off any other host if that ever changes.
        if (bound.kind !== "inject") return answered(rejectWithFault(msg, fault, "reply-guard"));
        const graphqlBody = verdict.class === "graphql" ? verdict.body : null;
        if (graphqlBody?.length === 0) return answered(rejectWithFault(msg, fault, "reply-guard"));
        const headers = withoutHeaders(msg.request?.headers, [...verdict.stripHeaders, AUTHORIZATION]);
        headers[AUTHORIZATION] = { values: [standInAuthorization(bound.host, credentialStandIn)] };
        const body = graphqlBody ?? (await req.body()).bytes;
        return {
          res: {
            action: TransformAction.TRANSFORM_ACTION_CONTINUE,
            modified_request: rewritten(msg.request ?? {}, { url: repositoryCaseTarget(bound.host, req.requestTarget), headers, body }),
          },
          graphqlBody,
        };
      }
      case "forward": {
        const headers = withoutHeaders(msg.request?.headers, verdict.stripHeaders);
        // A header map without a value makes iron-proxy keep the headers it holds, the client's Authorization among them (CTO Q2).
        if (!carriesHeaders(headers)) {
          return answered(rejectWithFault(msg, fault, "header-strip-empty"));
        }
        const { bytes } = await req.body();
        return answered({
          action: TransformAction.TRANSFORM_ACTION_CONTINUE,
          modified_request: rewritten(msg.request ?? {}, { url: req.requestTarget, headers, body: bytes }),
        });
      }
      case "deny":
      case "pending":
        return answered(reject(verdict.reply));
      case "passthrough":
        // The router sends a non-inject tunnel past the injector, so one that arrives here is a fault, never forwarded.
        return answered(rejectWithFault(msg, fault, "reply-guard"));
      default:
        // Exhaustive at build time; a value outside the type is still refused at run time.
        verdict satisfies never;
        return answered(rejectWithFault(msg, fault, "reply-guard"));
    }
  } catch {
    // F103 (PR-3b2): the hook has no Sentry (AC-L3); the fault notice crosses the channel and the dispatcher reports it
    // (cq-silent-fallback-must-mirror-to-sentry). No error text crosses: only the op.
    return answered(rejectWithFault(msg, fault, "handler-catch"));
  }
}
