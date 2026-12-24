// (#9859 Arm D) Cloudflare Sandbox trial Worker entrypoint.
// Reuses the DurableObject + ctx.container lifecycle and alarm pattern from
// soleur-ai/cloudflare-soleur/src/index.js, stripped of SoleurWeb/webui and public routes.
//
// Zero public exposure:
// - workers_dev = false, preview_urls = false, no zone routes.
// - All control endpoints require constant-time SHA-256 bearer match on TRIAL_CONTROL_TOKEN.
// - Never logs secrets, headers, request bodies, operator emails, or IP addresses.

import { DurableObject, WorkerEntrypoint } from "cloudflare:workers";
import { handleInterceptedFetch, probeWorkerdZlib } from "./egress-adapter.mjs";
import { verifyTrialClean } from "./inventory.mjs";
import {
  createSyntheticProbeUpstreamFetch,
  getProbeSpec,
  isSyntheticProbeUrl,
  SYNTHETIC_PROBE_HOST,
} from "./probes.mjs";
import {
  execBoundedSession,
  startBoundedSession,
  stopBoundedSession,
} from "./spend-guard.mjs";

const DEFAULT_IDLE_MS = 5 * 60_000;
const MAX_SESSION_TTL_MS = 15 * 60_000;
const ID_RE = /^[a-zA-Z0-9._-]{1,64}$/;
const ALLOWED_INSTANCE_TYPES = new Set(["lite", "basic", "standard-1"]);

async function timingSafeEqual(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const enc = new TextEncoder();
  const [da, db] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(a)),
    crypto.subtle.digest("SHA-256", enc.encode(b)),
  ]);
  if (typeof crypto.subtle.timingSafeEqual === "function") {
    return crypto.subtle.timingSafeEqual(da, db);
  }
  const va = new Uint8Array(da);
  const vb = new Uint8Array(db);
  let diff = 0;
  for (let i = 0; i < va.byteLength; i++) diff |= va[i] ^ vb[i];
  return diff === 0;
}

function parseSleepMs(value) {
  const m = String(value ?? "5m").match(/^(\d+)m$/);
  if (!m) return DEFAULT_IDLE_MS;
  const minutes = Number(m[1]);
  if (!Number.isFinite(minutes) || minutes <= 0) return DEFAULT_IDLE_MS;
  return Math.min(minutes * 60_000, MAX_SESSION_TTL_MS);
}

function parseInjectHosts(raw) {
  if (typeof raw !== "string" || raw.trim() === "") return [];
  return raw.split(",").map((s) => s.trim().toLowerCase()).filter(Boolean);
}

function isValidHttpsApprovalUrl(raw) {
  if (typeof raw !== "string" || raw === "") return false;
  try {
    const parsed = new URL(raw);
    return parsed.protocol === "https:" && parsed.username === "" && parsed.password === "";
  } catch {
    return false;
  }
}

function getSandboxStub(env, sessionId) {
  const ns = env.TRIAL_JURISDICTION === "eu" && typeof env.TRIAL_SANDBOX.jurisdiction === "function"
    ? env.TRIAL_SANDBOX.jurisdiction("eu")
    : env.TRIAL_SANDBOX;
  return ns.get(ns.idFromName(sessionId));
}

function jsonNoStore(data, status = 200) {
  return Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
}

async function readBoundedText(stream, maxBytes = 32_768) {
  if (!stream) return "";
  const reader = stream.getReader();
  const chunks = [];
  let total = 0;
  let truncated = false;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      const bytes = value instanceof Uint8Array
        ? value
        : ArrayBuffer.isView(value)
          ? new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
          : value instanceof ArrayBuffer
            ? new Uint8Array(value)
            : new TextEncoder().encode(String(value));
      if (total + bytes.byteLength > maxBytes) {
        const keep = maxBytes - total;
        if (keep > 0) chunks.push(bytes.slice(0, keep));
        truncated = true;
        await reader.cancel().catch(() => {});
        break;
      }
      chunks.push(bytes);
      total += bytes.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
  const merged = new Uint8Array(chunks.reduce((acc, c) => acc + c.byteLength, 0));
  let offset = 0;
  for (const c of chunks) {
    merged.set(c, offset);
    offset += c.byteLength;
  }
  const text = new TextDecoder().decode(merged);
  return truncated ? `${text}\n[truncated]` : text;
}

export class OutboundEgressBridge extends WorkerEntrypoint {
  async fetch(request) {
    const session = this.ctx.props?.session;
    const approvalUrl = this.env.SYNTHETIC_APPROVAL_URL;
    const approvalToken = this.env.SYNTHETIC_APPROVAL_TOKEN;
    const decoyStore = this.ctx.props?.decoyCredential;
    const configuredHosts = parseInjectHosts(this.env.TRIAL_INJECT_HOSTS);
    const injectHosts = configuredHosts.includes(SYNTHETIC_PROBE_HOST)
      ? configuredHosts
      : [...configuredHosts, SYNTHETIC_PROBE_HOST];
    let reqUrl = null;
    try {
      reqUrl = new URL(request.url);
    } catch {
      reqUrl = null;
    }
    const isSyntheticHost = isSyntheticProbeUrl(reqUrl);
    const clientAuthSeen = request.headers.get("authorization");

    return handleInterceptedFetch({
      request,
      session,
      injectHosts,
      sni: this.ctx.props?.sni ?? null,
      resolveCredential: async (boundSession) => {
        if (boundSession.sessionId !== session?.sessionId) return null;
        return decoyStore ?? null;
      },
      upstreamFetch: isSyntheticHost
        ? createSyntheticProbeUpstreamFetch({
            session,
            decoyCredential: decoyStore,
            clientAuthSeen,
          })
        : undefined,
      decide: async (intercepted, boundSession) => {
        if (isSyntheticHost) {
          if (reqUrl.pathname === "/deny") {
            return {
              outcome: "deny",
              reason: "synthetic-approval-denied",
              reply: {
                status: 403,
                contentType: "application/json",
                body: JSON.stringify({ reason: "synthetic-approval-denied", sessionId: boundSession.sessionId }),
              },
            };
          }
          return { outcome: "inject", reason: "synthetic-trial-probe" };
        }
        if (!isValidHttpsApprovalUrl(approvalUrl) || !approvalToken) {
          return {
            outcome: "deny",
            reason: "approval-unavailable",
            reply: { status: 403, contentType: "application/json", body: JSON.stringify({ reason: "approval-unavailable" }) },
          };
        }
        const startedAt = Date.now();
        const res = await fetch(approvalUrl, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            Authorization: `Bearer ${approvalToken}`,
          },
          body: JSON.stringify({
            sessionId: boundSession.sessionId,
            tenantId: boundSession.tenantId,
            method: intercepted.method,
            host: intercepted.host,
            sni: intercepted.sni,
            requestTarget: intercepted.requestTarget,
            headers: intercepted.headers,
          }),
          redirect: "error",
          signal: AbortSignal.timeout(5_000),
        });
        console.log(JSON.stringify({
          event: "cf_trial.approval_probe",
          status: res.status,
          durationMs: Date.now() - startedAt,
        }));
        if (!res.ok) {
          await res.body?.cancel?.().catch(() => {});
          return {
            outcome: "deny",
            reason: "approval-refused",
            reply: { status: 403, contentType: "application/json", body: JSON.stringify({ reason: "approval-refused" }) },
          };
        }
        return res.json();
      },
    });
  }
}

export class TrialSandbox extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    if (ctx.container?.running) {
      const idleMs = parseSleepMs(env.TRIAL_SLEEP_AFTER);
      ctx.waitUntil(ctx.container.setInactivityTimeout(idleMs).catch(() => {}));
    }
  }

  async inspectRuntime() {
    const c = this.ctx.container;
    const proto = c ? Object.getPrototypeOf(c) : null;
    const methods = proto ? Object.getOwnPropertyNames(proto).sort() : [];
    return {
      hasContainer: Boolean(c),
      running: Boolean(c?.running),
      containerMethods: methods,
      hasInterceptOutboundHttps: typeof c?.interceptOutboundHttps === "function",
      hasInterceptOutboundHttp: typeof c?.interceptOutboundHttp === "function",
      hasExec: typeof c?.exec === "function",
      jurisdiction: this.env.TRIAL_JURISDICTION ?? "eu",
      instanceType: this.env.TRIAL_INSTANCE_TYPE ?? null,
      maxInstances: this.env.TRIAL_MAX_INSTANCES ?? null,
    };
  }

  async activeSession() {
    if (!this.ctx.container?.running) {
      return null;
    }
    const current = await this.ctx.storage.get("activeSessionId");
    return typeof current === "string" ? current : null;
  }

  async startSession({ sessionId, tenantId, decoyCredential }) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const expiresAt = Number(this.env.TRIAL_EXPIRES_AT);
      if (!Number.isFinite(expiresAt) || Date.now() >= expiresAt) {
        const err = new Error("trial_expired");
        err.code = "trial_expired";
        throw err;
      }

      const instanceType = this.env.TRIAL_INSTANCE_TYPE;
      if (typeof instanceType !== "string" || !ALLOWED_INSTANCE_TYPES.has(instanceType)) {
        throw new Error("invalid_instance_type");
      }

      const container = this.ctx.container;
      if (!container) {
        throw new Error("container_binding_unavailable");
      }
      if (container.running) {
        const current = await this.ctx.storage.get("activeSessionId");
        const code = current === sessionId ? "session_already_running" : "slot_busy";
        const err = new Error(code);
        err.code = code;
        throw err;
      }
      if (typeof container.interceptOutboundHttps !== "function") {
        // Fail closed: never boot a container with enableInternet=true unintercepted or on cleartext fallback.
        throw new Error("egress_interception_unavailable");
      }

      const idleMs = parseSleepMs(this.env.TRIAL_SLEEP_AFTER);
      const startedAt = Date.now();

      await this.ctx.storage.put("activeSessionId", sessionId);
      await this.ctx.storage.setAlarm(Date.now() + MAX_SESSION_TTL_MS);

      try {
        const bridge = this.ctx.exports.OutboundEgressBridge({
          props: { session: { sessionId, tenantId }, decoyCredential },
        });
        await container.interceptOutboundHttps(SYNTHETIC_PROBE_HOST, bridge);

        container.start({
          image: container.images.trial,
          instance: instanceType,
          enableInternet: true,
          env: {
            TRIAL_SESSION_ID: sessionId,
            TRIAL_TENANT_ID: tenantId,
          },
        });
        await container.setInactivityTimeout(idleMs);
      } catch (err) {
        if (container.running) {
          await container.destroy().catch(() => {});
        }
        await this.ctx.storage.delete("activeSessionId").catch(() => {});
        await this.ctx.storage.deleteAlarm().catch(() => {});
        throw err;
      }

      return {
        started: true,
        coldStartMs: Date.now() - startedAt,
        instanceType,
        jurisdiction: this.env.TRIAL_JURISDICTION ?? "eu",
        interceptedHost: SYNTHETIC_PROBE_HOST,
      };
    });
  }

  async execProbe(expectedSessionId, probeId) {
    const spec = getProbeSpec(probeId);
    if (!spec) {
      const err = new Error("invalid_probe_id");
      err.code = "invalid_probe_id";
      throw err;
    }
    const container = this.ctx.container;
    if (!container?.running) {
      const err = new Error("session_not_found");
      err.code = "session_not_found";
      throw err;
    }
    const current = await this.ctx.storage.get("activeSessionId");
    if (current !== expectedSessionId) {
      const err = new Error("session_not_found");
      err.code = "session_not_found";
      throw err;
    }
    const startedAt = Date.now();
    const controller = new AbortController();
    let exited = false;
    const timer = setTimeout(() => {
      if (!exited) controller.abort();
    }, 45_000);
    try {
      const proc = await container.exec(spec.argv, {
        cwd: "/home/node",
        user: "1000:1000",
        env: spec.env,
        pty: false,
        signal: controller.signal,
      });
      const [stdout, stderr, exitCode] = await Promise.all([
        readBoundedText(proc.stdout),
        readBoundedText(proc.stderr),
        proc.exitCode.then((code) => {
          exited = true;
          return code;
        }),
      ]);
      return {
        probeId,
        exitCode,
        durationMs: Date.now() - startedAt,
        stdout: stdout.trim(),
        stderr: stderr.trim(),
      };
    } finally {
      exited = true;
      clearTimeout(timer);
    }
  }

  async stopSession(expectedSessionId) {
    return this.ctx.blockConcurrencyWhile(async () => {
      if (typeof expectedSessionId === "string") {
        const current = await this.ctx.storage.get("activeSessionId");
        if (current !== expectedSessionId) {
          return { stopped: false };
        }
      }
      if (this.ctx.container?.running) {
        await this.ctx.container.destroy();
      }
      await this.ctx.storage.delete("activeSessionId");
      await this.ctx.storage.deleteAlarm();
      return { stopped: true };
    });
  }

  alarm() {
    return this.stopSession();
  }
}

export default {
  async fetch(request, env) {
    try {
      const auth = request.headers.get("Authorization") ?? "";
      const expected = env.TRIAL_CONTROL_TOKEN ? `Bearer ${env.TRIAL_CONTROL_TOKEN}` : "";
      if (!expected || !(await timingSafeEqual(auth, expected))) {
        return new Response(null, { status: 403, headers: { "Cache-Control": "no-store" } });
      }

      const url = new URL(request.url);
      if (request.method === "GET" && url.pathname === "/probe/zlib") {
        return jsonNoStore(probeWorkerdZlib());
      }

      if (request.method === "GET" && url.pathname === "/probe/runtime") {
        const stub = getSandboxStub(env, "trial-slot-1");
        const doRuntime = await stub.inspectRuntime();
        return jsonNoStore({
          workerColo: request.cf?.colo ?? null,
          workerCountry: request.cf?.country ?? null,
          doRuntime,
        });
      }

      if (request.method === "POST" && url.pathname === "/probe/session/exec") {
        let body;
        try {
          body = await request.json();
        } catch {
          return jsonNoStore({ error: "invalid_json" }, 400);
        }
        if (typeof body?.sessionId !== "string" || !ID_RE.test(body.sessionId) ||
            typeof body?.probeId !== "string" || !getProbeSpec(body.probeId)) {
          return jsonNoStore({ error: "invalid_exec_payload" }, 400);
        }
        try {
          return jsonNoStore(await execBoundedSession({
            maxInstances: env.TRIAL_MAX_INSTANCES,
            getSlot: (slotName) => getSandboxStub(env, slotName),
            sessionId: body.sessionId,
            probeId: body.probeId,
          }));
        } catch (err) {
          if (err?.code === "session_not_found" || err?.message === "session_not_found") {
            return jsonNoStore({ error: "session_not_found" }, 404);
          }
          if (err?.code === "invalid_probe_id" || err?.message === "invalid_probe_id") {
            return jsonNoStore({ error: "invalid_probe_id" }, 400);
          }
          throw err;
        }
      }

      if (request.method === "POST" && url.pathname === "/probe/session/start") {
        let body;
        try {
          body = await request.json();
        } catch {
          return jsonNoStore({ error: "invalid_json" }, 400);
        }
        if (typeof body?.sessionId !== "string" || !ID_RE.test(body.sessionId) ||
            typeof body?.tenantId !== "string" || !ID_RE.test(body.tenantId)) {
          return jsonNoStore({ error: "invalid_session_payload" }, 400);
        }
        try {
          return jsonNoStore(await startBoundedSession({
            maxInstances: env.TRIAL_MAX_INSTANCES,
            getSlot: (slotName) => getSandboxStub(env, slotName),
            sessionId: body.sessionId,
            tenantId: body.tenantId,
            decoyCredential: typeof body.decoyCredential === "string" ? body.decoyCredential : undefined,
          }));
        } catch (err) {
          if (err?.code === "trial_expired" || err?.message === "trial_expired") {
            return jsonNoStore({ error: "trial_expired" }, 410);
          }
          if (err?.code === "session_already_running" || err?.message === "session_already_running") {
            return jsonNoStore({ error: "session_already_running" }, 409);
          }
          if (err?.code === "max_instances_reached" || err?.message === "max_instances_reached") {
            return jsonNoStore({ error: "max_instances_reached" }, 429);
          }
          throw err;
        }
      }

      if (request.method === "POST" && url.pathname === "/probe/session/stop") {
        let body;
        try {
          body = await request.json();
        } catch {
          return jsonNoStore({ error: "invalid_json" }, 400);
        }
        if (typeof body?.sessionId !== "string" || !ID_RE.test(body.sessionId)) {
          return jsonNoStore({ error: "invalid_session_id" }, 400);
        }
        return jsonNoStore(await stopBoundedSession({
          maxInstances: env.TRIAL_MAX_INSTANCES,
          getSlot: (slotName) => getSandboxStub(env, slotName),
          sessionId: body.sessionId,
        }));
      }

      if (request.method === "GET" && url.pathname === "/probe/inventory-clean") {
        const prefix = typeof env.TRIAL_WORKER_NAME === "string" && env.TRIAL_WORKER_NAME !== ""
          ? env.TRIAL_WORKER_NAME
          : "soleur-cf-sandbox-trial";
        const summary = await verifyTrialClean({
          accountId: env.CLOUDFLARE_ACCOUNT_ID ?? "",
          token: env.TRIAL_INVENTORY_TOKEN ?? "",
          prefix,
        });
        return jsonNoStore(summary);
      }

      return new Response(null, { status: 404, headers: { "Cache-Control": "no-store" } });
    } catch (err) {
      const SAFE_ERRORS = new Set([
        "egress_interception_unavailable",
        "invalid_instance_type",
        "container_binding_unavailable",
        "invalid_max_instances",
      ]);
      const code = SAFE_ERRORS.has(err?.code)
        ? err.code
        : SAFE_ERRORS.has(err?.message)
          ? err.message
          : "internal_error";
      return jsonNoStore({ error: code }, 500);
    }
  },
};
