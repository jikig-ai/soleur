/**
 * The Cloudflare outbound HTTPS Worker harness of the shared credential-broker conformance table
 * (#9859 Arm D, ADR-325 Amendment 2026-12-10).
 *
 * Each `RequestSpec` is carried as a real WHATWG `Request` into `handleCloudflareOutboundRequest`
 * over the real `createInterceptor(world.deps, world.session, CLOUDFLARE_CAPABILITIES)` wrapped
 * with `withDecideFault`:
 *   - `capabilities`: `{ connect: false, sni: true, duplicateHeaders: false }` (Cloudflare
 *     outbound Workers intercept TLS/HTTPS per host rather than an HTTP CONNECT proxy, and WHATWG
 *     `Headers` folds duplicates).
 *   - `expresses`: `{ rawTarget: false, rawMethod: false, rawAuthority: false, rawHeaderNames: false,
 *     connectRoutesBySni: true }` (WHATWG `URL`/`Request`/`Headers` canonicalizes targets, methods,
 *     authorities, and rejects invalid header names).
 *
 * Imports no row expectation: only the world, the core's public module, and the Cloudflare adapter.
 */
import { createInterceptor, type BrokerVerdict, type Interceptor } from "@/server/credential-broker/intercept";
import { CLOUDFLARE_CAPABILITIES, handleCloudflareOutboundRequest } from "@/server/egress-adapters/cloudflare/handler";

import {
  fakeSecrets,
  fakeUpstream,
  runScript,
  summarize,
  withDecideFault,
  type Carrier,
  type CarrierResult,
  type Harness,
  type RequestSpec,
  type World,
} from "./world";

const CLOUDFLARE_EXPRESSES: Harness["expresses"] = Object.freeze({
  rawTarget: false,
  rawMethod: false,
  rawAuthority: false,
  rawHeaderNames: false,
  connectRoutesBySni: true,
  emptyHeaderKeys: false,
});

function buildFetchRequest(spec: RequestSpec): Request {
  const url = `https://${spec.host}${spec.requestTarget}`;
  const headers = new Headers();
  for (const [name, value] of spec.headers) {
    headers.append(name, value);
  }
  const method = spec.method;
  const upper = method.toUpperCase();
  const hasBody = upper !== "GET" && upper !== "HEAD" && spec.body.byteLength > 0;
  return new Request(url, {
    method,
    headers,
    body: hasBody ? new Uint8Array(spec.body) : undefined,
  });
}

function cloudflareCarrier(world: World): Carrier {
  const baseInterceptor = withDecideFault(world, createInterceptor(world.deps, world.session, CLOUDFLARE_CAPABILITIES));
  return {
    async send(spec: RequestSpec): Promise<CarrierResult> {
      const recorded: { verdict: BrokerVerdict | null } = { verdict: null };
      const recording: Pick<Interceptor, "decide"> = {
        async decide(req) {
          const verdict = await baseInterceptor.decide(req);
          recorded.verdict = verdict;
          return verdict;
        },
      };

      const request = buildFetchRequest(spec);
      const readSource = world.bodySource(spec);
      const decision = await handleCloudflareOutboundRequest(recording, {
        request,
        sni: spec.sni,
        readBody: readSource,
      });

      const parsedUrl = new URL(request.url);
      const forwardedBase = {
        method: request.method,
        host: parsedUrl.host,
        requestTarget: `${parsedUrl.pathname}${parsedUrl.search}`,
      };

      if (decision.action === "passthrough") {
        const headers: Array<readonly [string, string]> = [];
        request.headers.forEach((value, name) => headers.push([name, value] as const));
        fakeUpstream({ ...forwardedBase, headers, body: world.rawBody(spec) });
        return summarize({ outcome: "passthrough" });
      }

      if (decision.action === "inject") {
        const forwarded = {
          ...forwardedBase,
          headers: decision.forwardedHeaders,
          body: decision.forwardedBody,
        };
        fakeUpstream(fakeSecrets(forwarded, { continued: true }));
        return {
          outcome: "inject",
          reason: null,
          subreason: null,
          class: decision.class,
          approvalId: decision.approvalId,
          reply: null,
        };
      }

      // Reject: surface the verdict reason/subreason if decide() produced one, else internal refusal.
      const lastVerdict = recorded.verdict;
      if (lastVerdict && (lastVerdict.outcome === "deny" || lastVerdict.outcome === "pending")) {
        return {
          ...summarize(lastVerdict),
          reply: decision.reply,
        };
      }
      return {
        outcome: "deny",
        reason: "internal",
        subreason: null,
        class: null,
        approvalId: null,
        reply: decision.reply,
      };
    },
  };
}

export const harness: Harness = {
  name: "cloudflare",
  capabilities: CLOUDFLARE_CAPABILITIES,
  expresses: CLOUDFLARE_EXPRESSES,
  kind: "adapter",
  run: (input) => runScript(input, cloudflareCarrier),
};
