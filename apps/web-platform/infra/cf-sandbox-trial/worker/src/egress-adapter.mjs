// Transport-neutral outbound HTTPS interception adapter for #9859 Arm D.
// Implements the four adapter obligations of apps/web-platform/server/credential-broker/intercept-contract.ts:
//   1. Bounded body read (at most cap + 1 bytes; reports { bytes, complete }).
//   2. Memoized body() so forwarded bytes are byte-identical to scanned bytes.
//   3. Credential attached ONLY on verdict === "inject", ONLY to an explicit HTTPS inject host
//      without userinfo or unexpected port, ONLY in Authorization.
//   4. stripHeaders (plus Authorization and Idempotency-Key) removed before forwarding.
//
// Also includes probeWorkerdZlib() to discharge ADR-325 Amendment 2026-12-10 item 2:
// verifying whether inflateRawSync/inflateSync ({ info: true, maxOutputLength }), engine.bytesWritten,
// ERR_BUFFER_TOO_LARGE, and zlib.crc32 work on workerd or fail closed.
//
// NOTE (AC-B12a inject-host census): this file holds zero literal inject hostnames; callers must
// supply configured `injectHosts` explicitly (empty default fails closed).

import zlib from "node:zlib";

export const DEFAULT_BODY_CAP_BYTES = 3 * 1024 * 1024;
const NULL_BODY_STATUSES = new Set([204, 205, 304]);

function jsonError(status, error) {
  return new Response(JSON.stringify({ error }), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

/**
 * Probes the exact Node zlib APIs relied upon by server/credential-broker/{classify,fast-forward}.ts
 * (ADR-325 Amendment 2026-12-10 item 2). Returns fail-closed capabilities without throwing.
 */
export function probeWorkerdZlib() {
  const payload = Buffer.from("soleur-arm-d-zlib-probe-payload");
  const trailer = Buffer.from("TRAILING-BYTES");
  const result = {
    inflateRawInfoBytesWritten: false,
    inflateInfoBytesWritten: false,
    maxOutputLengthEnforced: false,
    crc32Available: false,
    failClosedReady: true,
    errors: [],
  };

  try {
    const raw = zlib.deflateRawSync(payload);
    const withTrailer = Buffer.concat([raw, trailer]);
    const out = zlib.inflateRawSync(withTrailer, { info: true, maxOutputLength: payload.length + 16 });
    if (
      out &&
      Buffer.isBuffer(out.buffer) &&
      out.buffer.equals(payload) &&
      typeof out.engine?.bytesWritten === "number" &&
      out.engine.bytesWritten === raw.length
    ) {
      result.inflateRawInfoBytesWritten = true;
    }
  } catch (err) {
    result.errors.push(`inflateRawSync:${err?.code ?? err?.name ?? "error"}`);
  }

  try {
    const def = zlib.deflateSync(payload);
    const withTrailer = Buffer.concat([def, trailer]);
    const out = zlib.inflateSync(withTrailer, { info: true, maxOutputLength: payload.length + 16 });
    if (
      out &&
      Buffer.isBuffer(out.buffer) &&
      out.buffer.equals(payload) &&
      typeof out.engine?.bytesWritten === "number" &&
      out.engine.bytesWritten === def.length
    ) {
      result.inflateInfoBytesWritten = true;
    }
  } catch (err) {
    result.errors.push(`inflateSync:${err?.code ?? err?.name ?? "error"}`);
  }

  try {
    const raw = zlib.deflateRawSync(payload);
    try {
      zlib.inflateRawSync(raw, { info: true, maxOutputLength: 4 });
      result.errors.push("maxOutputLength:did_not_throw");
    } catch (err) {
      if (err?.code === "ERR_BUFFER_TOO_LARGE") {
        result.maxOutputLengthEnforced = true;
      } else {
        result.errors.push(`maxOutputLength:${err?.code ?? err?.name ?? "error"}`);
      }
    }
  } catch (err) {
    result.errors.push(`maxOutputLengthSetup:${err?.code ?? err?.name ?? "error"}`);
  }

  try {
    if (typeof zlib.crc32 === "function") {
      const sum = zlib.crc32(payload);
      if (Number.isInteger(sum) && sum >>> 0 === sum) {
        result.crc32Available = true;
      }
    }
  } catch (err) {
    result.errors.push(`crc32:${err?.code ?? err?.name ?? "error"}`);
  }

  return result;
}

/**
 * Reads at most `capBytes + 1` bytes from a Request body and memoizes the in-flight Promise
 * synchronously so concurrent callers share one read (adapter obligations 1 & 2).
 */
export function makeBoundedBodyReader(request, capBytes = DEFAULT_BODY_CAP_BYTES) {
  let memoPromise = null;

  async function readOnce() {
    if (!request.body) {
      return { bytes: new Uint8Array(0), complete: true };
    }
    const reader = request.body.getReader();
    const limit = capBytes + 1;
    const chunks = [];
    let total = 0;
    let complete = true;
    try {
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        if (total + value.byteLength >= limit) {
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
      reader.releaseLock?.();
    }
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return { bytes, complete: complete && bytes.length <= capBytes };
  }

  return function readBody() {
    if (memoPromise === null) {
      memoPromise = readOnce();
    }
    return memoPromise;
  };
}

function normalizeHeaderName(name) {
  return String(name).trim().toLowerCase().replaceAll("_", "-");
}

/** Whether a path starts at GraphQL, in any spelling. One that cannot be decoded counts as one. */
function isGraphqlPath(pathname) {
  try {
    return decodeURIComponent(pathname.split("/").find((segment) => segment !== "") ?? "").toLowerCase() === "graphql";
  } catch {
    return true;
  }
}

function renderDenyReply(verdict) {
  const fallback = new Response(JSON.stringify({ reason: verdict.reason ?? verdict.outcome }), {
    status: 403,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
  const reply = verdict.reply;
  if (!reply || typeof reply !== "object") return fallback;
  const status = reply.status;
  const contentType = reply.contentType;
  const body = reply.body;
  if (!Number.isInteger(status) || status < 200 || status > 599) return fallback;
  if (typeof contentType !== "string" || contentType.trim() === "") return fallback;
  const isValidBody = typeof body === "string" || body instanceof Uint8Array;
  if (!isValidBody) return fallback;
  const bodyLen = typeof body === "string" ? body.length : body.byteLength;
  if (NULL_BODY_STATUSES.has(status) && bodyLen > 0) return fallback;
  return new Response(NULL_BODY_STATUSES.has(status) ? null : body, {
    status,
    headers: { "Content-Type": contentType, "Cache-Control": "no-store" },
  });
}

/**
 * Wraps a Fetch Request into the transport-neutral InterceptedRequest shape and applies
 * the returned BrokerVerdict (passthrough | inject | deny | pending) fail-closed.
 */
export async function handleInterceptedFetch({
  request,
  session,
  decide,
  resolveCredential,
  upstreamFetch = fetch,
  injectHosts = [],
  sni = null,
  bodyCapBytes = DEFAULT_BODY_CAP_BYTES,
}) {
  if (!session?.sessionId || !session?.tenantId) {
    return jsonError(403, "missing_session_binding");
  }

  let url;
  try {
    url = new URL(request.url);
  } catch {
    return jsonError(400, "invalid_request_url");
  }

  if (url.protocol !== "https:" || url.username !== "" || url.password !== "") {
    return jsonError(403, "unsafe_egress_url");
  }

  // Use url.host (NOT url.hostname) so explicit non-default ports like :8443 are preserved and rejected.
  const host = url.host.toLowerCase();
  const headers = [...request.headers.entries()];
  const body = makeBoundedBodyReader(request, bodyCapBytes);

  const intercepted = {
    method: request.method,
    host,
    connectTarget: null,
    sni: typeof sni === "string" && sni !== "" ? sni : null,
    requestTarget: `${url.pathname}${url.search}`,
    headers,
    body,
  };

  let verdict;
  try {
    verdict = await decide(intercepted, session);
  } catch {
    return jsonError(503, "broker_unavailable");
  }

  if (!verdict || !["passthrough", "inject", "deny", "pending"].includes(verdict.outcome)) {
    return jsonError(500, "invalid_verdict");
  }

  if (verdict.outcome === "deny" || verdict.outcome === "pending") {
    return renderDenyReply(verdict);
  }

  if (verdict.outcome === "passthrough") {
    // Obligation 1/row 6: never read or truncate the request body on passthrough.
    try {
      return await upstreamFetch(request, { redirect: "error" });
    } catch {
      return jsonError(502, "upstream_fetch_failed");
    }
  }

  // verdict.outcome === "inject"
  // The core writes the body of a GraphQL read (#14892). This trial only sends the client's, so it refuses that class, and
  // GraphQL's address too: the deciding service need not name a class.
  if (verdict.class === "graphql" || (host === "api.github.com" && isGraphqlPath(url.pathname))) return jsonError(403, "unsupported_class");
  const allowedHosts = Array.isArray(injectHosts)
    ? injectHosts.filter((h) => typeof h === "string" && h.trim() !== "").map((h) => h.trim().toLowerCase())
    : [];
  if (!allowedHosts.includes(host)) {
    return jsonError(403, "non_inject_host");
  }

  const method = request.method.toUpperCase();
  const hasBody = method !== "GET" && method !== "HEAD";
  let forwardBody;
  if (hasBody) {
    const read = await body();
    if (!read.complete || read.bytes.byteLength > bodyCapBytes) {
      return jsonError(413, "body_cap_exceeded");
    }
    forwardBody = read.bytes;
  }

  let credential;
  try {
    credential = await resolveCredential(session);
  } catch {
    return jsonError(503, "credential_unavailable");
  }
  if (typeof credential !== "string" || !credential) {
    return jsonError(503, "credential_unavailable");
  }

  const forwardHeaders = new Headers();
  const stripSet = new Set((verdict.stripHeaders ?? []).map(normalizeHeaderName));
  stripSet.add("authorization");
  stripSet.add("idempotency-key");
  for (const [k, v] of headers) {
    if (stripSet.has(normalizeHeaderName(k))) continue;
    forwardHeaders.append(k, v);
  }
  forwardHeaders.set("Authorization", `Bearer ${credential}`);

  try {
    return await upstreamFetch(url.href, {
      method: request.method,
      headers: forwardHeaders,
      body: forwardBody,
      redirect: "error",
    });
  } catch {
    return jsonError(502, "upstream_fetch_failed");
  }
}
