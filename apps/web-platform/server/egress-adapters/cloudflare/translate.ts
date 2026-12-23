/**
 * Translates a WHATWG Fetch `Request` delivered by a Cloudflare outbound HTTPS Worker into the
 * transport-neutral `InterceptedRequest` (#9859 Arm D, ADR-325).
 *
 * Carrier capabilities:
 * - `connect: false` (no HTTP CONNECT tunnel; Cloudflare intercepts at the outbound TLS/HTTP layer).
 * - `sni: true` (carrier terminates TLS and vouches for the SNI).
 * - `duplicateHeaders: false` (WHATWG `Headers` folds duplicate header names and lowercases keys).
 *
 * Obligations 1 & 2:
 * - Reads at most `VEND_BODY_CAP_BYTES + 1` bytes from `request.body` and reports `complete: bytes.length <= VEND_BODY_CAP_BYTES`.
 * - Memoizes the first `body()` call so every subsequent caller receives the exact same object/bytes.
 */
import { VEND_BODY_CAP_BYTES, type InterceptedBody, type InterceptedRequest } from "@/server/credential-broker/intercept";

import type { CloudflareOutboundInput } from "./types";

const EMPTY_BYTES = new Uint8Array(0);

function nonEmptyString(value: unknown): string | null {
  return typeof value === "string" && value !== "" ? value : null;
}

async function readBoundedStream(stream: ReadableStream<Uint8Array> | null, capBytes: number): Promise<InterceptedBody> {
  if (stream === null) return { bytes: EMPTY_BYTES, complete: true };
  const reader = stream.getReader();
  const limit = capBytes + 1;
  const chunks: Uint8Array[] = [];
  let total = 0;
  let complete = true;
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      if (total + value.byteLength > limit) {
        const take = limit - total;
        if (take > 0) chunks.push(value.subarray(0, take));
        total = limit;
        complete = false;
        await reader.cancel();
        break;
      }
      chunks.push(value);
      total += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { bytes, complete: complete && bytes.length <= capBytes };
}

function headerEntriesWithHost(headers: Headers, host: string): ReadonlyArray<readonly [string, string]> {
  const pairs: Array<readonly [string, string]> = [];
  let hasHost = false;
  headers.forEach((value, name) => {
    if (name.toLowerCase() === "host") hasHost = true;
    pairs.push(Object.freeze([name, value] as const));
  });
  // WHATWG Fetch omits `Host` from `request.headers`; synthesize when absent and host is non-empty (G8).
  if (!hasHost && host !== "") pairs.push(Object.freeze(["Host", host] as const));
  return Object.freeze(pairs);
}

export function fromCloudflareOutboundRequest(input: CloudflareOutboundInput): InterceptedRequest {
  const url = new URL(input.request.url);
  const host = url.host;
  const requestTarget = `${url.pathname}${url.search}`;
  let memo: Promise<InterceptedBody> | null = null;

  return {
    method: input.request.method,
    host,
    connectTarget: null,
    sni: nonEmptyString(input.sni),
    requestTarget,
    headers: headerEntriesWithHost(input.request.headers, host),
    body(): Promise<InterceptedBody> {
      if (memo === null) {
        memo = input.readBody ? input.readBody() : readBoundedStream(input.request.body, VEND_BODY_CAP_BYTES);
      }
      return memo;
    },
  };
}
