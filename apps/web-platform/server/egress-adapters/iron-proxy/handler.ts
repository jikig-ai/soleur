/**
 * The iron-proxy transform hook, in process (#11637 PR-3b1; CTO F67, F84, F88, F98, F103): a decoded `TransformRequestRequest`
 * in, a `TransformRequestResponse` out. The gRPC server, mTLS, the socket and the router-credential check are PR-3b2's.
 *
 * - `inject` -> CONTINUE. When a header named in `stripHeaders` (lowercased, `_` read as `-`, trimmed) is present, the
 *   response carries `modified_request`: the original request minus those headers, its body the very bytes `body()` returned
 *   (adapter obligations 2 and 4). Otherwise no `modified_request`, and iron-proxy forwards the original. The credential is
 *   iron-proxy's secrets transform's to attach, after this hook and only on CONTINUE; no verdict carries one (obligation 3).
 * - `deny`, `pending` -> REJECT with the core's reply: status, `content-type`, body.
 * - `passthrough` -> REJECT with the core's `internalReply(request.host)`: the router sends only inject-host tunnels, and tunnel-less requests (F105), to the
 *   injector, so a passthrough here means the router and the core disagree, and the request must not reach the credential
 *   stage (F88).
 * - A `decide()` that rejects or throws, or an outcome this adapter does not know -> REJECT with the core's
 *   `internalReply(request.host)` (F88, F103). The adapter renders no reply of its own: every reply the client sees is the
 *   core's (403, JSON on the API hosts, text/plain otherwise; the fault is carried by reason `internal`, not by the status).
 */
import { internalReply, type BrokerReply, type CarrierCapabilities, type Interceptor } from "@/server/credential-broker/intercept";

import { fromTransformRequest } from "./translate";
import { TransformAction, type HeaderValues, type HttpRequest, type TransformRequestRequest, type TransformRequestResponse } from "./types";

/** What iron-proxy vouches for (F84): the CONNECT target, the terminated SNI, and every header value in order. */
export const IRON_PROXY_CAPABILITIES: Readonly<CarrierCapabilities> = Object.freeze({ connect: true, sni: true, duplicateHeaders: true });

const normalizeHeaderName = (name: string) => name.trim().toLowerCase().replace(/_/g, "-");

function reject(reply: Readonly<BrokerReply>): TransformRequestResponse {
  return {
    action: TransformAction.TRANSFORM_ACTION_REJECT,
    response: {
      status_code: reply.status,
      headers: { "content-type": { values: [reply.contentType] } },
      body: new TextEncoder().encode(reply.body),
    },
  };
}

/**
 * The request minus every header in `strip`, with `body` set to `bytes` (the bytes `body()` returned, never a second read of
 * the wire field, F98); or null when no such header is present (no `modified_request` then).
 */
function withoutHeaders(request: HttpRequest, strip: readonly string[], bytes: () => Promise<Uint8Array>): Promise<HttpRequest> | null {
  const names = new Set(strip.map(normalizeHeaderName));
  const kept: Record<string, HeaderValues> = {};
  let removed = false;
  for (const [name, hv] of Object.entries(request.headers ?? {})) {
    if (names.has(normalizeHeaderName(name))) removed = true;
    else kept[name] = hv;
  }
  if (!removed) return null;
  const rest: HttpRequest = {};
  for (const key of Object.keys(request) as Array<keyof HttpRequest>) {
    if (key !== "body" && key !== "headers") Object.assign(rest, { [key]: request[key] });
  }
  return bytes().then((body) => ({ ...rest, headers: kept, body }));
}

export async function handleTransformRequest(interceptor: Pick<Interceptor, "decide">, msg: TransformRequestRequest): Promise<TransformRequestResponse> {
  try {
    const req = fromTransformRequest(msg);
    const verdict = await interceptor.decide(req);
    switch (verdict?.outcome) {
      case "inject": {
        const modified = withoutHeaders(msg.request ?? {}, verdict.stripHeaders ?? [], async () => (await req.body()).bytes);
        return modified === null
          ? { action: TransformAction.TRANSFORM_ACTION_CONTINUE }
          : { action: TransformAction.TRANSFORM_ACTION_CONTINUE, modified_request: await modified };
      }
      case "deny":
      case "pending":
        return reject(verdict.reply);
      default:
        return reject(internalReply(msg.request?.host ?? ""));
    }
  } catch {
    // Silent in process by design (PR-3b1 runs only in tests); PR-3b2 must mirror this catch to Sentry (cq-silent-fallback-must-mirror-to-sentry, F103).
    return reject(internalReply(msg.request?.host ?? ""));
  }
}
