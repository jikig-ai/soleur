/**
 * iron-proxy's decoded `TransformRequestRequest` -> the core's `InterceptedRequest` (#11637 PR-3b1; CTO F67, F71, F98). The
 * port of the spike's `fromTransformRequest` (test/infra/egress-injector-spike/approval-hook.mjs), narrowed to the contract:
 *
 * - `request.url` is the request-target byte for byte. It is never handed to a URL parser (WHATWG URL resolves `..` and
 *   `%2e%2e`, turns `\` into `/` and reads `//x` as an authority) and never cleaned or re-split here: the core's one
 *   `parseRequestTarget` splits the exact bytes iron-proxy forwards and refuses anything not canonical origin-form, an
 *   absolute-form url included (conformance row 42).
 * - `request.host` is `host`; `context.tunnel.target` is `connectTarget`; `context.sni` is `sni`. proto3 sends `""` for an
 *   unset string, which is read as "not supplied" (null).
 * - The header map becomes `[name, value]` pairs, one per value, names as iron-proxy sent them, map order then value order.
 * - `body()` reads the wire body once, on first call, and resolves the same object on every later call (adapter obligation
 *   2, F98). iron-proxy cuts a body at `VEND_BODY_CAP_BYTES + 1` (F71), so `complete` is `bytes.length <= cap` (obligation 1).
 *
 * Pure: no I/O, no environment, no gRPC type.
 */
import type { InterceptedBody, InterceptedRequest } from "@/server/credential-broker/intercept-contract"; // TODO(lead): switch to @/server/credential-broker/intercept
import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits"; // TODO(lead): switch to @/server/credential-broker/intercept

import type { HeaderValues, TransformRequestRequest } from "./types";

const EMPTY = new Uint8Array(0);

function nonEmpty(v: unknown): string | null {
  return typeof v === "string" && v !== "" ? v : null;
}

function headerPairs(map: Record<string, HeaderValues> | undefined): ReadonlyArray<readonly [string, string]> {
  const pairs: Array<readonly [string, string]> = [];
  for (const [name, hv] of Object.entries(map ?? {})) {
    for (const value of hv?.values ?? []) pairs.push(Object.freeze([name, String(value)] as const));
  }
  return Object.freeze(pairs);
}

export function fromTransformRequest(msg: TransformRequestRequest): InterceptedRequest {
  const request = msg.request ?? {};
  const context = msg.context ?? {};
  let memo: Promise<InterceptedBody> | null = null;
  return {
    method: String(request.method ?? ""),
    host: String(request.host ?? ""),
    connectTarget: nonEmpty(context.tunnel?.target),
    sni: nonEmpty(context.sni),
    requestTarget: String(request.url ?? ""),
    headers: headerPairs(request.headers),
    body() {
      if (memo === null) {
        const bytes = request.body ?? EMPTY;
        memo = Promise.resolve({ bytes, complete: bytes.length <= VEND_BODY_CAP_BYTES });
      }
      return memo;
    },
  };
}
