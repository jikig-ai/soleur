/**
 * Cloudflare Containers outbound HTTPS Worker adapter handler (#9859 Arm D, ADR-325).
 *
 * Bridges a WHATWG Fetch `Request` to `@/server/credential-broker/intercept` while upholding all
 * four adapter obligations from `intercept-contract.ts`:
 *   1. Bounded body read (`VEND_BODY_CAP_BYTES + 1`) via `fromCloudflareOutboundRequest`.
 *   2. Memoized `body()` bytes forwarded identically on `inject`, or for class `graphql` the verdict's body (#14892).
 *   3. Credential attachment happens ONLY in the caller's secrets stage on `action === "inject"`,
 *      and only after verifying HTTPS scheme without userinfo and complete bounded body.
 *   4. `stripHeaders` removed using `normalizeHeaderName` from `@/server/credential-broker/intercept`.
 *
 * Fail-closed: any rejected/thrown `decide()`, unsafe inject target/body, or unknown verdict
 * returns the core's `internalReply` (preserving CTO R1 git-protocol replies on git POST legs).
 */
import {
  API_HOST,
  GRAPHQL_TARGET,
  internalReply,
  mayBeGraphql,
  normalizeHeaderName,
  VEND_BODY_CAP_BYTES,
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

function safeMethodOf(input: CloudflareOutboundInput): string | null {
  try {
    const method = input?.request?.method;
    return typeof method === "string" && method !== "" ? method : null;
  } catch {
    return null;
  }
}

function rawFieldsOf(input: CloudflareOutboundInput): { host: string | null; method: string | null; requestTarget: string | null } {
  const method = safeMethodOf(input);
  try {
    const url = new URL(input.request.url);
    return {
      host: url.host || null,
      method,
      requestTarget: `${url.pathname}${url.search}` || null,
    };
  } catch {
    return { host: null, method, requestTarget: null };
  }
}

function isSafeHttpsInjectUrl(rawUrl: string): boolean {
  try {
    const url = new URL(rawUrl);
    return url.protocol === "https:" && url.username === "" && url.password === "";
  } catch {
    return false;
  }
}

/** The one address whose requests carry the core's own body. */
const GRAPHQL_URL = `https://${API_HOST}${GRAPHQL_TARGET}`;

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

function buildInjectedRequest(original: Request, stripHeaders: readonly string[], forwardedBody: Uint8Array): Request {
  const stripSet = new Set(stripHeaders.map(normalizeHeaderName));
  const outHeaders = new Headers();
  for (const [name, value] of original.headers.entries()) {
    if (stripSet.has(normalizeHeaderName(name))) continue;
    outHeaders.append(name, value);
  }
  const method = original.method.toUpperCase();
  const hasBody = method !== "GET" && method !== "HEAD" && forwardedBody.byteLength > 0;
  return new Request(original.url, {
    method: original.method,
    headers: outHeaders,
    body: hasBody ? new Uint8Array(forwardedBody) : undefined,
    redirect: "error",
  });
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
        if (!isSafeHttpsInjectUrl(input.request.url)) {
          reportFault(fault, "unsafe-inject");
          return { action: "reject", outcome: "deny", response: cloudflareReplyToResponse(internalReply(rawFieldsOf(input))) };
        }
        const read = await req.body();
        const method = req.method.toUpperCase();
        const hasBodyOnBodylessMethod = (method === "GET" || method === "HEAD") && read.bytes.byteLength > 0;
        if (!read.complete || read.bytes.byteLength > VEND_BODY_CAP_BYTES || hasBodyOnBodylessMethod) {
          reportFault(fault, "unsafe-inject");
          return { action: "reject", outcome: "deny", response: cloudflareReplyToResponse(internalReply(rawFieldsOf(input))) };
        }
        const graphql = verdict.class === "graphql";
        if (graphql ? input.request.url !== GRAPHQL_URL || verdict.body.byteLength === 0 : mayBeGraphql(req.host, req.requestTarget)) {
          reportFault(fault, "unsafe-inject");
          return { action: "reject", outcome: "deny", response: cloudflareReplyToResponse(internalReply(rawFieldsOf(input))) };
        }
        // The client's length is that of the client's body, so it goes when the body does.
        const strip = graphql ? [...verdict.stripHeaders, "content-length"] : (verdict.stripHeaders ?? []);
        const request = buildInjectedRequest(input.request, strip, graphql ? verdict.body : read.bytes);
        return {
          action: "inject",
          class: verdict.class,
          approvalId: verdict.approvalId,
          request,
        };
      }
      case "deny":
      case "pending":
        return {
          action: "reject",
          outcome: verdict.outcome,
          response: cloudflareReplyToResponse(verdict.reply),
        };
      case "forward":
        // PR-3e (CTO O5): not carried out here yet. ADR-325: this adapter needs a forward arm before any production use.
        reportFault(fault, "unsupported-outcome");
        return { action: "reject", outcome: "deny", response: cloudflareReplyToResponse(internalReply(rawFieldsOf(input))) };
      default: {
        // Exhaustive at build time; a value outside the type is still refused at run time.
        verdict satisfies never;
        reportFault(fault, "unsupported-outcome");
        return { action: "reject", outcome: "deny", response: cloudflareReplyToResponse(internalReply(rawFieldsOf(input))) };
      }
    }
  } catch {
    reportFault(fault, "handler-catch");
    return { action: "reject", outcome: "deny", response: cloudflareReplyToResponse(internalReply(rawFieldsOf(input))) };
  }
}
