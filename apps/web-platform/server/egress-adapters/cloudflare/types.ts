/**
 * Cloudflare Containers outbound HTTPS Worker adapter types (#9859 Arm D, ADR-325).
 *
 * Pure Fetch/WHATWG types only — no `cloudflare:*` or `@cloudflare/*` runtime imports so the
 * adapter runs identically in Node/Vitest conformance and in `workerd`.
 */
import type { InjectClass } from "@/server/credential-broker/intercept";

/** One outbound HTTPS request delivered to a Cloudflare outbound Worker (`interceptOutboundHttps`). */
export interface CloudflareOutboundInput {
  /** WHATWG Request delivered by workerd's outbound interception hook. */
  request: Request;
  /** TLS SNI terminated by the carrier, when known (null if absent). */
  sni: string | null;
}

/** Fault op emitted when the Cloudflare adapter fails closed internally. */
export type CloudflareOutboundFaultOp = "handler-catch" | "unsupported-outcome" | "unsafe-inject";

/** Best-effort fault notice sink (never throws back). */
export type CloudflareOutboundFaultSink = (op: CloudflareOutboundFaultOp) => void;

/** Adapter decision returned to the Cloudflare outbound Worker entrypoint. */
export type CloudflareOutboundDecision =
  | {
      action: "passthrough";
      /** Original request untouched (body never read); caller must fetch with `redirect: "error"`. */
      request: Request;
    }
  | {
      action: "inject";
      class: InjectClass;
      approvalId: string | null;
      /** Forwarded request with `stripHeaders` removed, memoized body attached, and `redirect: "error"`. */
      request: Request;
    }
  | {
      action: "reject";
      outcome: "deny" | "pending";
      response: Response;
    };
