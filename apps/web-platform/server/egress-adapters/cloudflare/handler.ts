/**
 * Cloudflare Containers outbound HTTPS Worker adapter handler (#9859 Arm D, ADR-325).
 *
 * Bridges a WHATWG Fetch `Request` to `@/server/credential-broker/intercept` while upholding all
 * four adapter obligations from `intercept-contract.ts`:
 *   1. Bounded body read (`VEND_BODY_CAP_BYTES + 1`) via `fromCloudflareOutboundRequest`.
 *   2. Memoized `body()` bytes forwarded identically on `inject`.
 *   3. Credential attachment happens ONLY in the caller's secrets stage on `action === "inject"`.
 *   4. `stripHeaders` removed using `normalizeHeaderName` from `@/server/credential-broker/intercept`.
 *
 * Fail-closed: any rejected/thrown `decide()` or unknown verdict returns the core's `internalReply`
 * (preserving CTO R1 git-protocol replies on git POST legs).
 */
import {
  internalReply,
  normalizeHeaderName,
  type BrokerReply,
  type CarrierCapabilities,
  type Interceptor,
} from "@/server/credential-broker/intercept";

import { fromCloudflareOutboundRequest } from "./translate";
import type {
  CloudflareOutboundDecision,
  CloudflareOutboundFaultOp,
  CloudflareOutboundFaultSink,
  CloudflareOutboundInput,
} from "./types";

/** Declared once for Cloudflare outbound HTTPS Workers (F84). */
export const CLOUDFLARE_CAPABILITIES: Readonly<CarrierCapabilities> = Object.freeze({
  connect: false,
  sni: true,
  duplicateHeaders: false,
});

const NO_FAULT: CloudflareOutboundFaultSink = () => {};

function reportFault(sink: CloudflareOutboundFaultSink, op: CloudflareOutboundFaultOp): void {
  try {
    sink(op);
  } catch {
    // Best-effort fault sink never masks the fail-closed refusal.
  }
}

function rawFieldsOf(input: CloudflareOutboundInput): { host: string | null; method: string | null; requestTarget: string | null } {
  try {
    const url = new URL(input.request.url);
    return {
      host: url.host || null,
      method: input.request.method || null,
      requestTarget: `${url.pathname}${url.search}` || null,
    };
  } catch {
    return { host: null, method: input?.request?.method ?? null, requestTarget: null };
  }
}

export function cloudflareReplyToResponse(reply: Readonly<BrokerReply>): Response {
  const body: BodyInit = typeof reply.body === "string" ? reply.body : new Uint8Array(reply.body);
  return new Response(body, {
    status: reply.status,
    headers: {
      "content-type": reply.contentType,
      "cache-control": "no-store",
    },
  });
}

function buildInjectedRequest(
  original: Request,
  stripHeaders: readonly string[],
  forwardedBody: Uint8Array,
): { request: Request; headers: ReadonlyArray<readonly [string, string]> } {
  const stripSet = new Set(stripHeaders.map(normalizeHeaderName));
  const outHeaders = new Headers();
  const keptPairs: Array<readonly [string, string]> = [];
  original.headers.forEach((value, name) => {
    if (stripSet.has(normalizeHeaderName(name))) return;
    outHeaders.append(name, value);
    keptPairs.push(Object.freeze([name, value] as const));
  });
  const method = original.method.toUpperCase();
  const hasBody = method !== "GET" && method !== "HEAD" && forwardedBody.byteLength > 0;
  const request = new Request(original.url, {
    method: original.method,
    headers: outHeaders,
    body: hasBody ? new Uint8Array(forwardedBody) : undefined,
    redirect: "error",
  });
  return { request, headers: Object.freeze(keptPairs) };
}

export async function handleCloudflareOutboundRequest(
  interceptor: Pick<Interceptor, "decide">,
  input: CloudflareOutboundInput,
  fault: CloudflareOutboundFaultSink = NO_FAULT,
): Promise<CloudflareOutboundDecision> {
  try {
    const req = fromCloudflareOutboundRequest(input);
    const verdict = await interceptor.decide(req);
    switch (verdict?.outcome) {
      case "passthrough":
        return { action: "passthrough", request: input.request };
      case "inject": {
        const method = req.method.toUpperCase();
        const forwardedBody = method === "GET" || method === "HEAD" ? new Uint8Array(0) : (await req.body()).bytes;
        const { request, headers } = buildInjectedRequest(input.request, verdict.stripHeaders ?? [], forwardedBody);
        return {
          action: "inject",
          class: verdict.class,
          approvalId: verdict.approvalId,
          request,
          forwardedBody,
          forwardedHeaders: headers,
        };
      }
      case "deny":
      case "pending":
        return {
          action: "reject",
          outcome: verdict.outcome,
          reply: verdict.reply,
          response: cloudflareReplyToResponse(verdict.reply),
        };
      default: {
        reportFault(fault, "unsupported-outcome");
        const reply = internalReply(rawFieldsOf(input));
        return { action: "reject", outcome: "deny", reply, response: cloudflareReplyToResponse(reply) };
      }
    }
  } catch {
    reportFault(fault, "handler-catch");
    const reply = internalReply(rawFieldsOf(input));
    return { action: "reject", outcome: "deny", reply, response: cloudflareReplyToResponse(reply) };
  }
}
