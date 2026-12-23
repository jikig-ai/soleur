/**
 * Cloudflare Containers outbound HTTPS Worker adapter types (#9859 Arm D, ADR-325).
 *
 * Pure Fetch/WHATWG types only — no `cloudflare:*` or `@cloudflare/*` runtime imports so the
 * adapter runs identically in Node/Vitest conformance and in `workerd`.
 */
import type { BrokerReply, InjectClass } from "@/server/credential-broker/intercept";

/** One outbound HTTPS request delivered to a Cloudflare outbound Worker (`interceptOutboundHttps`). */
export interface CloudflareOutboundInput {
  /** WHATWG Request delivered by workerd's outbound interception hook. */
  request: Request;
  /** TLS SNI terminated by the carrier, when known (null if absent). */
  sni: string | null;
  /** Optional explicit body reader override (used by tests to verify single-read memoization, F98). */
  readBody?: () => Promise<{ bytes: Uint8Array; complete: boolean }>;
}

/** Fault op emitted when the Cloudflare adapter fails closed internally. */
export type CloudflareOutboundFaultOp = "handler-catch" | "unsupported-outcome";

/** Best-effort fault notice sink (never throws back). */
export type CloudflareOutboundFaultSink = (op: CloudflareOutboundFaultOp) => void;

/** Adapter decision returned to the Cloudflare outbound Worker entrypoint. */
export type CloudflareOutboundDecision =
  | {
      action: "passthrough";
      request: Request;
    }
  | {
      action: "inject";
      class: InjectClass;
      approvalId: string | null;
      /** Forwarded request with `stripHeaders` removed and memoized body bytes attached. */
      request: Request;
      /** Exact scanned body bytes forwarded upstream (obligation 2). */
      forwardedBody: Uint8Array;
      /** Forwarded header entries after `stripHeaders` removal (obligation 4). */
      forwardedHeaders: ReadonlyArray<readonly [string, string]>;
    }
  | {
      action: "reject";
      outcome: "deny" | "pending";
      reply: Readonly<BrokerReply>;
      response: Response;
    };
