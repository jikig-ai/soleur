// keyward Worker entry point (ADR-341): routing, size caps, source IP.
//
// One Durable Object class, KeywardDO, plays two roles by instance name:
// "_control" (global lock, registry, nonces, telemetry failures) and one
// instance per label. Labels match LABEL_RE, which cannot produce "_control",
// and must be in LABELS: any other label is 404 before a DO is touched.
// The Worker is not a security boundary: every signature is verified inside
// the DO. The only binding is the KEYWARD namespace (CTO C2).

import { LABELS, LIMITS, ORIGIN } from "./config.js";
import { LABEL_RE, LABEL_SCOPED_ADMIN_OPS } from "./policy.js";
import { CONTROL, doStub, emit, handleControl, internalRequest, json } from "./control-do.js";
import { handleLabel } from "./label-do.js";

const LABEL_ROUTES = {
  "/v1/release": "release",
  "/v1/enroll": "enroll",
  ...Object.fromEntries(LABEL_SCOPED_ADMIN_OPS.map((op) => [`/v1/admin/${op}`, op])),
};
const CONTROL_ROUTES = {
  "/v1/admin/lock": "lock",
  "/v1/admin/arm": "arm",
  "/v1/admin/status": "status",
};

export class KeywardDO {
  constructor(state, env) {
    this.state = state;
    this.env = env;
  }

  async fetch(request) {
    const [, kind, op] = new URL(request.url).pathname.split("/");
    try {
      if (kind === "control") return await handleControl(this.state, this.env, op, request);
      if (kind === "label") return await handleLabel(this.state, this.env, op, request);
    } catch {
      const label = kind === "label" ? request.headers.get("x-kw-label") || null : null;
      emit(this.state, this.env, { event: "refusal", reason: "internal", label, op }, { inControl: kind === "control" });
      return json(500, { error: "internal" });
    }
    return json(404, { error: "not_found" });
  }
}

// The stream is cancelled once it crosses the cap, so a chunked body (no
// declared length) is never buffered whole before the check.
async function readCapped(request, max) {
  const declared = Number(request.headers.get("content-length") ?? "0");
  if (declared > max) return null;
  if (!request.body) return "";
  const reader = request.body.getReader();
  const buf = new Uint8Array(max);
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (total + value.byteLength > max) {
      await reader.cancel().catch(() => {});
      return null;
    }
    buf.set(value, total);
    total += value.byteLength;
  }
  return new TextDecoder().decode(buf.subarray(0, total));
}

async function forward(ctx, env, stub, kind, op, args) {
  try {
    const res = await stub.fetch(internalRequest(kind, op, args));
    return new Response(res.body, { status: res.status, headers: { "content-type": "application/json", "cache-control": "no-store" } });
  } catch {
    emit(ctx, env, { event: "refusal", reason: "do_unavailable", label: args.label || null, op });
    return json(503, { error: "unavailable" });
  }
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    // Every signature binds ORIGIN (crypto.js canonical), so keyward answers at ORIGIN
    // and nowhere else: a preview, version or route URL added later reaches no handler.
    if (url.origin !== ORIGIN) return json(404, { error: "not_found" });
    const path = url.pathname;

    if (path === "/health") {
      if (request.method !== "GET") return json(405, { error: "method" });
      try {
        const res = await doStub(env, CONTROL).fetch(internalRequest("control", "health"));
        const j = await res.json();
        return json(200, { status: res.ok && j.degraded === false ? "ok" : "degraded" });
      } catch {
        return json(200, { status: "degraded" });
      }
    }

    if (path === "/v1/window-open") {
      if (request.method !== "GET") return json(405, { error: "method" });
      // C7: prd only, a boolean only.
      if (url.searchParams.get("label") !== "prd") return json(404, { error: "not_found" });
      try {
        const res = await doStub(env, "prd").fetch(internalRequest("label", "window-open", { label: "prd" }));
        const j = await res.json();
        return json(200, { open: j.open === true });
      } catch {
        // Unauthenticated, so the reason is throttled like forward()'s.
        emit(ctx, env, { event: "refusal", reason: "do_unavailable", label: "prd", op: "window-open" });
        return json(503, { error: "unavailable" });
      }
    }

    const labelOp = LABEL_ROUTES[path];
    const controlOp = CONTROL_ROUTES[path];
    if (!labelOp && !controlOp) return json(404, { error: "not_found" });
    if (request.method !== "POST") return json(405, { error: "method" });

    const bodyText = await readCapped(request, LIMITS.maxBodyBytes);
    if (bodyText === null) return json(413, { error: "too_large" });
    const ip = request.headers.get("cf-connecting-ip") ?? "";
    const sig = request.headers.get("sig") ?? "";

    if (controlOp) return forward(ctx, env, doStub(env, CONTROL), "control", controlOp, { sig, ip, bodyText });

    let label;
    try {
      label = JSON.parse(bodyText)?.label;
    } catch {
      label = undefined;
    }
    if (typeof label !== "string" || !LABEL_RE.test(label)) return json(400, { error: "label" });
    // Not emitted: an unknown label is cheap noise, and it never reaches a DO.
    if (!LABELS.includes(label)) return json(404, { error: "not_found" });
    return forward(ctx, env, doStub(env, label), "label", labelOp, { sig, ip, label, bodyText });
  },
};
