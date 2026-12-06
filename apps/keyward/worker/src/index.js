// keyward Worker entry point (ADR-341): routing, size caps, source IP.
//
// One Durable Object class, KeywardDO, plays two roles by instance name:
// "_control" (global lock, registry, nonces, telemetry failures) and one
// instance per label. Labels match LABEL_RE, which cannot produce "_control".
// The Worker is not a security boundary: every signature is verified inside
// the DO. The only binding is the KEYWARD namespace (CTO C2).

import { LIMITS } from "./config.js";
import { LABEL_RE } from "./policy.js";
import { CONTROL, doStub, handleControl, internalRequest, json } from "./control-do.js";
import { handleLabel } from "./label-do.js";

const LABEL_ROUTES = {
  "/v1/release": "release",
  "/v1/enroll": "enroll",
  "/v1/admin/window": "window",
  "/v1/admin/ack-recovery": "ack-recovery",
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
      return json(500, { error: "internal" });
    }
    return json(404, { error: "not_found" });
  }
}

async function readCapped(request, max) {
  const declared = Number(request.headers.get("content-length") ?? "0");
  if (declared > max) return null;
  const buf = new Uint8Array(await request.arrayBuffer());
  return buf.length > max ? null : new TextDecoder().decode(buf);
}

async function forward(stub, kind, op, args) {
  try {
    const res = await stub.fetch(internalRequest(kind, op, args));
    return new Response(res.body, { status: res.status, headers: { "content-type": "application/json", "cache-control": "no-store" } });
  } catch {
    return json(503, { error: "unavailable" });
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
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

    if (controlOp) return forward(doStub(env, CONTROL), "control", controlOp, { sig, ip, bodyText });

    let label;
    try {
      label = JSON.parse(bodyText)?.label;
    } catch {
      label = undefined;
    }
    if (typeof label !== "string" || !LABEL_RE.test(label)) return json(400, { error: "label" });
    return forward(doStub(env, label), "label", labelOp, { sig, ip, label, bodyText });
  },
};
