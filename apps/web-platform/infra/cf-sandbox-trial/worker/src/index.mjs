// (#9859 Arm D) Cloudflare Sandbox trial Worker entrypoint.
// Reuses the DurableObject + ctx.container lifecycle and alarm pattern from
// soleur-ai/cloudflare-soleur/src/index.js, stripped of SoleurWeb/webui and public routes.
//
// Zero public exposure:
// - workers_dev = false, preview_urls = false, no zone routes.
// - All control endpoints require constant-time bearer match on TRIAL_CONTROL_TOKEN.
// - Never logs secrets, headers, request bodies, operator emails, or IP addresses.

import { DurableObject, WorkerEntrypoint } from "cloudflare:workers";
import { handleInterceptedFetch, probeWorkerdZlib } from "./egress-adapter.mjs";
import { verifyTrialClean } from "./inventory.mjs";

const DEFAULT_IDLE_MS = 5 * 60_000;
const MAX_SESSION_TTL_MS = 15 * 60_000;

function timingSafeEqual(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const ab = new TextEncoder().encode(a);
  const bb = new TextEncoder().encode(b);
  if (ab.byteLength !== bb.byteLength) return false;
  let diff = 0;
  for (let i = 0; i < ab.byteLength; i++) diff |= ab[i] ^ bb[i];
  return diff === 0;
}

function parseSleepMs(value) {
  const m = String(value ?? "5m").match(/^(\d+)m$/);
  if (!m) return DEFAULT_IDLE_MS;
  return Math.min(Number(m[1]) * 60_000, MAX_SESSION_TTL_MS);
}

export class OutboundEgressBridge extends WorkerEntrypoint {
  async fetch(request) {
    const session = this.ctx.props?.session;
    const approvalUrl = this.env.SYNTHETIC_APPROVAL_URL;
    const decoyStore = this.ctx.props?.decoyCredential;

    return handleInterceptedFetch({
      request,
      session,
      resolveCredential: async (boundSession) => {
        if (boundSession.sessionId !== session?.sessionId) return null;
        return decoyStore ?? null;
      },
      decide: async (intercepted, boundSession) => {
        if (!approvalUrl) {
          return {
            outcome: "deny",
            reason: "approval-unavailable",
            reply: { status: 403, contentType: "application/json", body: JSON.stringify({ reason: "approval-unavailable" }) },
          };
        }
        const startedAt = Date.now();
        const res = await fetch(approvalUrl, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            sessionId: boundSession.sessionId,
            tenantId: boundSession.tenantId,
            method: intercepted.method,
            host: intercepted.host,
            requestTarget: intercepted.requestTarget,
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
  }

  async startSession({ sessionId, tenantId, decoyCredential }) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const container = this.ctx.container;
      const idleMs = parseSleepMs(this.env.TRIAL_SLEEP_AFTER);
      const startedAt = Date.now();

      await this.ctx.storage.setAlarm(Date.now() + MAX_SESSION_TTL_MS);

      const bridge = this.ctx.exports.OutboundEgressBridge({
        props: { session: { sessionId, tenantId }, decoyCredential },
      });
      if (typeof container.interceptOutboundHttps === "function") {
        await container.interceptOutboundHttps(bridge);
      } else if (typeof container.interceptOutboundHttp === "function") {
        await container.interceptOutboundHttp("*", bridge);
      }

      if (!container.running) {
        container.start({
          image: container.images.trial,
          instance: "basic",
          enableInternet: true,
          env: {
            TRIAL_SESSION_ID: sessionId,
            TRIAL_TENANT_ID: tenantId,
          },
        });
        await container.setInactivityTimeout(idleMs);
      }

      return {
        started: true,
        coldStartMs: Date.now() - startedAt,
        jurisdiction: this.env.TRIAL_JURISDICTION ?? "eu",
      };
    });
  }

  async stopSession() {
    return this.ctx.blockConcurrencyWhile(async () => {
      if (this.ctx.container?.running) {
        await this.ctx.container.destroy();
      }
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
    const auth = request.headers.get("Authorization") ?? "";
    const expected = env.TRIAL_CONTROL_TOKEN ? `Bearer ${env.TRIAL_CONTROL_TOKEN}` : "";
    if (!expected || !timingSafeEqual(auth, expected)) {
      return new Response(null, { status: 403 });
    }

    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/probe/zlib") {
      return Response.json(probeWorkerdZlib(), { headers: { "Cache-Control": "no-store" } });
    }

    if (request.method === "POST" && url.pathname === "/probe/session/start") {
      const body = await request.json();
      const ns = env.TRIAL_JURISDICTION === "eu" && typeof env.TRIAL_SANDBOX.jurisdiction === "function"
        ? env.TRIAL_SANDBOX.jurisdiction("eu")
        : env.TRIAL_SANDBOX;
      const stub = ns.get(ns.idFromName(String(body.sessionId)));
      return Response.json(await stub.startSession(body), { headers: { "Cache-Control": "no-store" } });
    }

    if (request.method === "POST" && url.pathname === "/probe/session/stop") {
      const body = await request.json();
      const ns = env.TRIAL_JURISDICTION === "eu" && typeof env.TRIAL_SANDBOX.jurisdiction === "function"
        ? env.TRIAL_SANDBOX.jurisdiction("eu")
        : env.TRIAL_SANDBOX;
      const stub = ns.get(ns.idFromName(String(body.sessionId)));
      return Response.json(await stub.stopSession(), { headers: { "Cache-Control": "no-store" } });
    }

    if (request.method === "GET" && url.pathname === "/probe/inventory-clean") {
      const summary = await verifyTrialClean({
        accountId: env.CLOUDFLARE_ACCOUNT_ID ?? "",
        token: env.TRIAL_INVENTORY_TOKEN ?? "",
        prefix: "soleur-cf-sandbox-trial",
      });
      return Response.json(summary, { headers: { "Cache-Control": "no-store" } });
    }

    return new Response(null, { status: 404 });
  },
};
