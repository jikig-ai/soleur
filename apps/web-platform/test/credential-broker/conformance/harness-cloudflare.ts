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
 *     connectRoutesBySni: true, emptyHeaderKeys: false, forward: false }` (PR-3e, CTO O5: the adapter refuses a forward).
 *
 * Mirrors the reference adapter harness:
 *   - No test-only body override on the adapter: attaches a counting `request.body` getter that
 *     streams wire bytes cut at `VEND_BODY_CAP_BYTES + 1` (so `readBoundedStream` runs on every row,
 *     passthrough asserts 0 body reads, and row 46 tests F98 single-read memoization).
 *   - On `inject`, reads method/url/headers/body/redirect directly from `decision.request`.
 *   - On `reject`, decodes status/content-type/cache-control/body directly from `decision.response`.
 *
 * Imports no row expectation: only the world, the core's public module, and the Cloudflare adapter.
 */
import {
  createInterceptor,
  VEND_BODY_CAP_BYTES,
  type BrokerReply,
  type BrokerVerdict,
  type Interceptor,
} from "@/server/credential-broker/intercept";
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
  forward: false,
});

/** Wire bytes delivered to workerd: at most cap + 1 bytes; an incomplete body is cut at cap + 1 (F71). */
function wireBytes(bytes: Uint8Array, complete: boolean): Uint8Array {
  const cut = VEND_BODY_CAP_BYTES + 1;
  if (bytes.length >= cut) return bytes.slice(0, cut);
  if (complete) return bytes;
  const out = new Uint8Array(cut);
  out.set(bytes);
  return out;
}

function streamOf(bytes: Uint8Array): ReadableStream<Uint8Array> {
  return new ReadableStream<Uint8Array>({
    start(controller) {
      if (bytes.byteLength > 0) controller.enqueue(bytes);
      controller.close();
    },
  });
}

function buildFetchRequest(spec: RequestSpec, world: World): Request {
  if (spec.host === "") {
    throw new Error("cloudflare harness: empty authority cannot be represented as a WHATWG https URL");
  }
  const url = `https://${spec.host}${spec.requestTarget}`;
  const headers = new Headers();
  for (const [name, value] of spec.headers) {
    headers.append(name, value);
  }
  const request = new Request(url, { method: spec.method, headers });
  const upper = spec.method.toUpperCase();
  const isBodylessEmpty = (upper === "GET" || upper === "HEAD") && spec.body.byteLength === 0 && spec.complete;
  const delivered = wireBytes(spec.body, spec.complete);
  const count = world.bodySource(spec);
  let reads = 0;

  Object.defineProperty(request, "body", {
    enumerable: true,
    configurable: true,
    get() {
      reads++;
      void count();
      if (isBodylessEmpty) return null;
      return streamOf(reads > 1 && spec.secondBody ? new Uint8Array(spec.secondBody) : delivered);
    },
  });

  return request;
}

async function decodeRejectResponse(response: Response): Promise<BrokerReply> {
  if (response.headers.get("cache-control") !== "no-store") {
    throw new Error(`cloudflare harness: REJECT missing cache-control: no-store (got ${String(response.headers.get("cache-control"))})`);
  }
  const contentType = response.headers.get("content-type");
  const status = response.status;
  const bytes = new Uint8Array(await response.arrayBuffer());
  if (contentType === "application/json" || contentType === "text/plain" || contentType === "application/vnd.git-lfs+json") {
    return { status, contentType, body: Buffer.from(bytes).toString("utf8") };
  }
  if (contentType === "application/x-git-receive-pack-result" || contentType === "application/x-git-upload-pack-result") {
    return { status, contentType, body: bytes };
  }
  throw new Error(`cloudflare harness: REJECT with unexpected content-type ${String(contentType)}`);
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

      const request = buildFetchRequest(spec, world);
      const decision = await handleCloudflareOutboundRequest(recording, {
        request,
        sni: spec.sni,
      });

      if (decision.action === "passthrough") {
        const parsedUrl = new URL(decision.request.url);
        const headers: Array<readonly [string, string]> = [];
        for (const [name, value] of decision.request.headers.entries()) headers.push([name, value] as const);
        fakeUpstream({
          method: decision.request.method,
          host: parsedUrl.host,
          requestTarget: `${parsedUrl.pathname}${parsedUrl.search}`,
          headers,
          body: world.rawBody(spec),
        });
        return summarize({ outcome: "passthrough" });
      }

      if (decision.action === "inject") {
        if (decision.request.redirect !== "error") {
          throw new Error(`cloudflare harness: INJECT request redirect must be "error" (got ${decision.request.redirect})`);
        }
        const parsedUrl = new URL(decision.request.url);
        const headers: Array<readonly [string, string]> = [];
        for (const [name, value] of decision.request.headers.entries()) headers.push([name, value] as const);
        const bodyBytes = new Uint8Array(await decision.request.arrayBuffer());
        // `fetch` writes the length of the body it sends when the request names none (#14892).
        if (bodyBytes.length > 0 && !decision.request.headers.has("content-length")) headers.push(["content-length", String(bodyBytes.length)]);
        const forwarded = {
          method: decision.request.method,
          host: parsedUrl.host,
          requestTarget: `${parsedUrl.pathname}${parsedUrl.search}`,
          headers,
          body: bodyBytes,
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

      const reply = await decodeRejectResponse(decision.response);
      const lastVerdict = recorded.verdict;
      if (lastVerdict && (lastVerdict.outcome === "deny" || lastVerdict.outcome === "pending")) {
        return { ...summarize(lastVerdict), reply };
      }
      return { outcome: "deny", reason: "internal", subreason: null, class: null, approvalId: null, reply };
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
