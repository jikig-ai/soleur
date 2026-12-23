// Transport-neutral outbound HTTPS interception adapter for #9859 Arm D.
// Implements the four adapter obligations of apps/web-platform/server/credential-broker/intercept-contract.ts:
//   1. Bounded body read (at most cap + 1 bytes; reports { bytes, complete }).
//   2. Memoized body() so forwarded bytes are byte-identical to scanned bytes.
//   3. Credential attached ONLY on verdict === "inject", ONLY to an inject host, ONLY in Authorization.
//   4. stripHeaders removed before forwarding.
//
// Also includes probeWorkerdZlib() to discharge ADR-325 Amendment 2026-12-10 item 2:
// verifying whether zlib ({ info: true }, engine.bytesWritten, zlib.crc32) works on workerd
// or fails closed.

import zlib from "node:zlib";

export const DEFAULT_BODY_CAP_BYTES = 3 * 1024 * 1024;
export const DEFAULT_INJECT_HOSTS = Object.freeze([
  "github.com",
  "api.github.com",
  "uploads.github.com",
  "codeload.github.com",
]);

/**
 * Probes the three Node zlib APIs relied upon by server/credential-broker/{classify,fast-forward}.ts
 * (ADR-325 Amendment 2026-12-10 item 2). Returns fail-closed capabilities without throwing.
 */
export function probeWorkerdZlib() {
  const payload = Buffer.from("soleur-arm-d-zlib-probe");
  const result = {
    gzipInfoBytesWritten: false,
    inflateInfoBytesWritten: false,
    crc32Available: false,
    failClosedReady: true,
    errors: [],
  };

  try {
    const gz = zlib.gzipSync(payload);
    const out = zlib.gunzipSync(gz, { info: true });
    if (out && Buffer.isBuffer(out.buffer) && out.buffer.equals(payload) &&
        typeof out.engine?.bytesWritten === "number" && out.engine.bytesWritten > 0) {
      result.gzipInfoBytesWritten = true;
    }
  } catch (err) {
    result.errors.push(`gunzipSync:${err?.code ?? err?.name ?? "error"}`);
  }

  try {
    const def = zlib.deflateSync(payload);
    const out = zlib.inflateSync(def, { info: true });
    if (out && Buffer.isBuffer(out.buffer) && out.buffer.equals(payload) &&
        typeof out.engine?.bytesWritten === "number" && out.engine.bytesWritten > 0) {
      result.inflateInfoBytesWritten = true;
    }
  } catch (err) {
    result.errors.push(`inflateSync:${err?.code ?? err?.name ?? "error"}`);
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
 * Reads at most `capBytes + 1` bytes from a Request body and memoizes the result
 * (adapter obligations 1 & 2).
 */
export function makeBoundedBodyReader(request, capBytes = DEFAULT_BODY_CAP_BYTES) {
  let memo;
  return async function readBody() {
    if (memo) return memo;
    if (!request.body) {
      memo = { bytes: new Uint8Array(0), complete: true };
      return memo;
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
      reader.releaseLock?.();
    }
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    memo = { bytes, complete };
    return memo;
  };
}

function normalizeHeaderName(name) {
  return String(name).trim().toLowerCase().replaceAll("_", "-");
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
  injectHosts = DEFAULT_INJECT_HOSTS,
  bodyCapBytes = DEFAULT_BODY_CAP_BYTES,
}) {
  if (!session?.sessionId || !session?.tenantId) {
    return new Response(JSON.stringify({ error: "missing_session_binding" }), {
      status: 403,
      headers: { "Content-Type": "application/json" },
    });
  }

  const url = new URL(request.url);
  const host = url.hostname.toLowerCase();
  const headers = [...request.headers.entries()];
  const body = makeBoundedBodyReader(request, bodyCapBytes);

  const intercepted = {
    method: request.method,
    host,
    connectTarget: null,
    sni: host,
    requestTarget: `${url.pathname}${url.search}`,
    headers,
    body,
  };

  let verdict;
  try {
    verdict = await decide(intercepted, session);
  } catch {
    return new Response(JSON.stringify({ error: "broker_unavailable" }), {
      status: 503,
      headers: { "Content-Type": "application/json" },
    });
  }

  if (!verdict || !["passthrough", "inject", "deny", "pending"].includes(verdict.outcome)) {
    return new Response(JSON.stringify({ error: "invalid_verdict" }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }

  if (verdict.outcome === "deny" || verdict.outcome === "pending") {
    const reply = verdict.reply ?? {
      status: verdict.outcome === "pending" ? 403 : 403,
      contentType: "application/json",
      body: JSON.stringify({ reason: verdict.reason ?? verdict.outcome }),
    };
    return new Response(reply.body, {
      status: reply.status,
      headers: { "Content-Type": reply.contentType, "Cache-Control": "no-store" },
    });
  }

  const forwardHeaders = new Headers();
  const stripSet = new Set((verdict.stripHeaders ?? []).map(normalizeHeaderName));
  for (const [k, v] of headers) {
    if (verdict.outcome === "inject" && stripSet.has(normalizeHeaderName(k))) continue;
    if (verdict.outcome === "inject" && normalizeHeaderName(k) === "authorization") continue;
    forwardHeaders.append(k, v);
  }

  if (verdict.outcome === "inject") {
    if (!injectHosts.includes(host)) {
      return new Response(JSON.stringify({ error: "non_inject_host" }), {
        status: 403,
        headers: { "Content-Type": "application/json" },
      });
    }
    const credential = await resolveCredential(session);
    if (typeof credential !== "string" || !credential) {
      return new Response(JSON.stringify({ error: "credential_unavailable" }), {
        status: 503,
        headers: { "Content-Type": "application/json" },
      });
    }
    forwardHeaders.set("Authorization", `Bearer ${credential}`);
  }

  const hasBody = !["GET", "HEAD"].includes(request.method.toUpperCase());
  const forwardBody = hasBody ? (await body()).bytes : undefined;
  return upstreamFetch(request.url, {
    method: request.method,
    headers: forwardHeaders,
    body: forwardBody,
    redirect: "error",
  });
}
