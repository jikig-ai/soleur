/**
 * The hook's two gRPC methods, as plain functions (#11637 PR-3b2; CTO 2026-12-11 Q1, Q3, Q7). `main.ts` registers these on
 * the gRPC server; the tests call them directly and through the proto encoder.
 *
 * - `TransformRequest`: a CONNECT goes to the CONNECT gate (`connect.ts`) and never to the core; everything else goes to
 *   `handleTransformRequest` over the session's interceptor. Before the handshake (no interceptor, no verifier) and after the
 *   chain is marked dead in the hook (injector gone, channel closed), every request is refused with the core's internal reply.
 * - `TransformResponse`: a constant CONTINUE (Q7): no `modified_response`, no channel request, no log. iron-proxy calls it after
 *   every forwarded request, and an error there turns the client's answer into 502.
 * - The reply guard (Q1): iron-proxy's `grpc.go` reads ANY action other than REJECT as CONTINUE, an UNSPECIFIED (0) or an
 *   absent action included (measured: an empty reply forwards with the credential). Every reply passes `guardRequestReply` /
 *   `guardResponseReply` before it is encoded: an action other than CONTINUE (1) or REJECT (2) becomes REJECT with the core's
 *   internal reply and the fault `reply-guard`. So does a CONTINUE that would forward iron-proxy's own copy of the request
 *   (PR-3e, CTO E7): it forwards the request it holds when `modified_request` is absent, and that request's headers when the
 *   modified header map is empty (measured, Phase 1.5). Only the CONNECT the gate admitted may CONTINUE bare. And so does a
 *   GraphQL request whose body is not, byte for byte, the one its verdict had (#14892): the credential stage has no rule for
 *   what such a body asks for. And so does any other request whose body is not the one that came, and every request whose body
 *   is over the cap (#14436): v0.67.0 of the injector sends the unread rest of a body on when the reply carries none.
 */
import { API_HOST, GRAPHQL_TARGET, mayBeGraphql, normalizeHost, VEND_BODY_CAP_BYTES, type Interceptor } from "@/server/credential-broker/intercept";

import { admitsConnect, isConnectRequest } from "./connect";
import { carriesHeaders, handleTransformRequest, internalRejection, rejectWithFault, type HookFaultSink } from "./handler";
import { TransformAction, type HttpRequest, type TransformRequestRequest, type TransformRequestResponse, type TransformResponseResponse } from "./types";

/** What the hook knows at the moment a call arrives. */
export interface HookServiceState {
  /** The session's interceptor, from the handshake; null before it. */
  interceptor: Pick<Interceptor, "decide"> | null;
  /** The session's credential stand-in, from the handshake; null before it. */
  credentialStandIn: string | null;
  /** The router-credential verifier (32 bytes), from the handshake; null before it. */
  routerVerifier: Uint8Array | null;
  /** True once the hook stopped deciding (injector gone, channel closed): every request is refused. */
  dead: boolean;
}

const isForwardingSafe = (action: unknown): boolean =>
  action === TransformAction.TRANSFORM_ACTION_CONTINUE || action === TransformAction.TRANSFORM_ACTION_REJECT;

/**
 * What a reply answers. `admitted-connect` is set only where the CONNECT gate said yes, never read from the message: a request
 * inside a tunnel can call itself CONNECT too.
 */
type RequestLeg = "admitted-connect" | "request";

const bodyOf = (request: HttpRequest | null | undefined): Uint8Array => request?.body ?? new Uint8Array(0);

/** Whether a request goes on with the body it may have: a GraphQL read with its verdict's, any other with exactly the one that came. */
function carriesRightBody(came: HttpRequest | null | undefined, forwarded: HttpRequest | null | undefined, graphqlBody: Uint8Array | null): boolean {
  // The hook never saw the rest of a longer body, so its reply cannot stand for the whole. Compared without a copy: up to 11 large
  // bodies are held at once, and row `rss-budget` counts this process.
  if (bodyOf(came).length > VEND_BODY_CAP_BYTES) return false;
  if (graphqlBody === null) return !mayBeGraphql(forwarded?.host ?? "", forwarded?.url ?? "") && Buffer.compare(bodyOf(came), bodyOf(forwarded)) === 0;
  const host = normalizeHost(forwarded?.host ?? "");
  return host.kind === "inject" && host.host === API_HOST && forwarded?.url === GRAPHQL_TARGET && graphqlBody.length > 0 && Buffer.compare(graphqlBody, bodyOf(forwarded)) === 0;
}

/**
 * Q1 and PR-3e: what is encoded for TransformRequest is a REJECT, a CONTINUE that carries its own request with at least one
 * header value and the right body, or the bare CONTINUE of an admitted CONNECT. Anything else is REJECT with the internal reply.
 *
 * @param graphqlBody - the body of a `graphql` verdict; null for every other request
 */
export function guardRequestReply(res: TransformRequestResponse | null | undefined, msg: TransformRequestRequest, leg: RequestLeg, fault: HookFaultSink, graphqlBody: Uint8Array | null = null): TransformRequestResponse {
  if (res != null && isForwardingSafe(res.action)) {
    const forwards = res.action === TransformAction.TRANSFORM_ACTION_CONTINUE;
    if (!forwards || leg === "admitted-connect" || (carriesHeaders(res.modified_request?.headers) && carriesRightBody(msg.request, res.modified_request, graphqlBody))) return res;
  }
  return rejectWithFault(msg, fault, "reply-guard");
}

/**
 * Q1 on the response leg: anything but CONTINUE or REJECT becomes a REJECT (iron-proxy answers the client 502, nothing is
 * attached). Today its only input is the frozen `TRANSFORM_RESPONSE_CONTINUE`, so the guard cannot fire; it is kept on purpose
 * as the Q1 belt for any future response-leg answer (design F-2).
 */
export function guardResponseReply(res: TransformResponseResponse | null | undefined, fault: HookFaultSink): TransformResponseResponse {
  if (res != null && isForwardingSafe(res.action)) return res;
  try {
    fault("reply-guard");
  } catch {
    // A failing notice changes no answer.
  }
  return { action: TransformAction.TRANSFORM_ACTION_REJECT };
}

/** The constant TransformResponse answer (Q7). Frozen: nothing can add a `modified_response`. */
export const TRANSFORM_RESPONSE_CONTINUE: Readonly<TransformResponseResponse> = Object.freeze({ action: TransformAction.TRANSFORM_ACTION_CONTINUE });

export interface HookService {
  transformRequest(msg: TransformRequestRequest): Promise<TransformRequestResponse>;
  transformResponse(): TransformResponseResponse;
}

export function createHookService(state: () => HookServiceState, fault: HookFaultSink): HookService {
  return {
    async transformRequest(msg) {
      let res: TransformRequestResponse;
      let leg: RequestLeg = "request";
      let graphqlBody: Uint8Array | null = null;
      try {
        const s = state();
        if (s.dead) res = internalRejection(msg);
        else if (isConnectRequest(msg)) {
          if (admitsConnect(msg, s.routerVerifier)) {
            leg = "admitted-connect";
            res = { action: TransformAction.TRANSFORM_ACTION_CONTINUE };
          } else {
            res = rejectWithFault(msg, fault, "connect-refused");
          }
        } else if (s.interceptor === null || s.credentialStandIn === null) res = internalRejection(msg);
        else ({ res, graphqlBody } = await handleTransformRequest(s.interceptor, msg, s.credentialStandIn, fault));
      } catch {
        res = rejectWithFault(msg, fault, "handler-catch");
      }
      return guardRequestReply(res, msg, leg, fault, graphqlBody);
    },
    transformResponse() {
      return guardResponseReply(TRANSFORM_RESPONSE_CONTINUE, fault);
    },
  };
}
