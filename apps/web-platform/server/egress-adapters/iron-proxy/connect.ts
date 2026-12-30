/**
 * The hook's CONNECT gate (#11637 PR-3b2; CTO 2026-12-11 Q3; CLO L20, memo section 15 items 2, 3 and 11). The pinned
 * injector's `tunnel_listen` is a TCP loopback listener with no authentication of its own (Phase 1.5: the binary refuses a
 * unix socket), and it hands the hook every synthetic CONNECT it receives, the client's `Proxy-Authorization` verbatim. This
 * check is therefore the only gate on the listener: a tunnel is admitted only when ALL of these hold, else it is refused.
 *
 * - The method is exactly `CONNECT`, there is no tunnel context, and the body is empty (measured shape, `connect-shape`).
 * - The header map carries exactly one `Proxy-Authorization` value, the name in any case, and the sha256 of that value
 *   equals the router-credential verifier from the handshake, compared in constant time. No verifier yet (before the
 *   handshake) refuses every CONNECT.
 * - `host` is `<h>:443` where `h` is exactly one of the four inject hosts (`isGithubInjectHost`, the canonical spelling the
 *   forwarder sends after lowercasing and stripping one trailing dot) and `normalizeHost(h)` reads it as that inject host.
 * - `url` is `//<host>` and `sni` is `h`.
 *
 * The value and its hash are not kept after the comparison (memo item 2). A refusal is an explicit REJECT with the core's
 * internal reply (so the injector answers 403 and opens no upstream connection) plus the fault notice `connect-refused`.
 * Pure: no I/O.
 */
import { createHash, timingSafeEqual } from "node:crypto";

import { isGithubInjectHost, normalizeHost } from "@/server/credential-broker/intercept";

import type { TransformRequestRequest } from "./types";

const PROXY_AUTHORIZATION = "proxy-authorization";

/** True when `msg` is the injector's synthetic CONNECT (any case of the method: a lower-case one is gated too, never decided by the core). */
export function isConnectRequest(msg: TransformRequestRequest): boolean {
  const method = msg?.request?.method;
  return typeof method === "string" && method.toUpperCase() === "CONNECT";
}

/**
 * Whether the injector may open this tunnel. `verifier` is the 32-byte sha256 the handshake delivered, or null before it.
 * Any shape this function does not expect is a refusal.
 */
export function admitsConnect(msg: TransformRequestRequest, verifier: Uint8Array | null): boolean {
  try {
    if (verifier === null || verifier.length !== 32) return false;
    const request = msg?.request;
    const context = msg?.context;
    if (!request || request.method !== "CONNECT") return false;
    // proto3 decodes an absent message field as null: any tunnel object at all, even an empty one, is not the synthetic CONNECT.
    if (context?.tunnel != null) return false;
    if ((request.body?.length ?? 0) !== 0) return false;

    const host = request.host;
    if (typeof host !== "string" || !host.endsWith(":443")) return false;
    const h = host.slice(0, -":443".length);
    if (!isGithubInjectHost(h)) return false;
    const normalized = normalizeHost(h);
    if (normalized.kind !== "inject" || normalized.host !== h) return false;
    if (request.url !== `//${host}`) return false;
    if (context?.sni !== h) return false;

    const values: string[] = [];
    for (const [name, hv] of Object.entries(request.headers ?? {})) {
      if (name.toLowerCase() !== PROXY_AUTHORIZATION) continue;
      for (const value of hv?.values ?? []) values.push(value);
    }
    if (values.length !== 1 || typeof values[0] !== "string") return false;
    const digest = createHash("sha256").update(values[0], "utf8").digest();
    return timingSafeEqual(digest, Buffer.from(verifier));
  } catch {
    return false;
  }
}
