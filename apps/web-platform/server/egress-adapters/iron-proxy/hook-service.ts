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
 *   internal reply and the fault `reply-guard`.
 */
import type { Interceptor } from "@/server/credential-broker/intercept";

import { admitsConnect, isConnectRequest } from "./connect";
import { handleTransformRequest, internalRejection, type HookFaultSink } from "./handler";
import { TransformAction, type TransformRequestRequest, type TransformRequestResponse, type TransformResponseResponse } from "./types";

/** What the hook knows at the moment a call arrives. */
export interface HookServiceState {
  /** The session's interceptor, from the handshake; null before it. */
  interceptor: Pick<Interceptor, "decide"> | null;
  /** The router-credential verifier (32 bytes), from the handshake; null before it. */
  routerVerifier: Uint8Array | null;
  /** True once the hook stopped deciding (injector gone, channel closed): every request is refused. */
  dead: boolean;
}

const isForwardingSafe = (action: unknown): boolean =>
  action === TransformAction.TRANSFORM_ACTION_CONTINUE || action === TransformAction.TRANSFORM_ACTION_REJECT;

/** Q1: only CONTINUE or REJECT is ever encoded for TransformRequest; anything else is REJECT with the internal reply. */
export function guardRequestReply(res: TransformRequestResponse | null | undefined, msg: TransformRequestRequest, fault: HookFaultSink): TransformRequestResponse {
  if (res != null && isForwardingSafe(res.action)) return res;
  try {
    fault("reply-guard");
  } catch {
    // A failing notice changes no answer.
  }
  return internalRejection(msg);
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
      try {
        const s = state();
        if (s.dead) res = internalRejection(msg);
        else if (isConnectRequest(msg)) {
          if (admitsConnect(msg, s.routerVerifier)) res = { action: TransformAction.TRANSFORM_ACTION_CONTINUE };
          else {
            fault("connect-refused");
            res = internalRejection(msg);
          }
        } else if (s.interceptor === null) res = internalRejection(msg);
        else res = await handleTransformRequest(s.interceptor, msg, fault);
      } catch {
        try {
          fault("handler-catch");
        } catch {
          // A failing notice changes no answer.
        }
        res = internalRejection(msg);
      }
      return guardRequestReply(res, msg, fault);
    },
    transformResponse() {
      return guardResponseReply(TRANSFORM_RESPONSE_CONTINUE, fault);
    },
  };
}
