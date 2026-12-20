/**
 * `POST /v1/reconcile` (ADR-352 D5 reconcile wire table, D7, D10, T8, F2).
 *
 * The tenant arrives as `tenantIdHash` only. An unexpired `erased_tenants` row answers the
 * signed `410 tenant_erased` before `ops` is read, for every opKey of that tenant. Otherwise
 * the row with the highest `(executionEpoch, stageAttempt)` for `WHERE op_key = ? AND
 * tenant_id_hash = ?` is reported, so an opKey alone cannot read another tenant's row; no row
 * (or a row under another runId) is `not_found`, echoing the request. Every reply echoes
 * `opKey`, `runId`, `executionEpoch` and `stageAttempt`, and carries `workspace`: whether the
 * answered attempt's own directory exists (the bound row's, else the requested attempt's).
 */

import { existsSync } from "node:fs";

import {
  parseReconcileRequest,
  type WireScalar,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { signedRefusal, unsignedRefusal, type RouteContext, type RouteOutcome, type VerifiedRequest } from "./request-auth.ts";
import { workspaceDirFor } from "./stage-runner.ts";

/**
 * Parses the verified body (headers bound to the body) and makes the synchronous reconcile
 * decision. Records the request nonce on every signed answer.
 */
export function decideReconcile(ctx: RouteContext, verified: VerifiedRequest, json: unknown): RouteOutcome {
  const parsed = parseReconcileRequest(json, { opKey: verified.opKeyHeader, executionEpoch: verified.executionEpochHeader });
  if (!parsed.ok) return unsignedRefusal(400, "invalid_envelope");
  const req = parsed.value;
  const { store, clock } = ctx;
  const now = clock.now();
  return store.transaction((): RouteOutcome => {
    store.insertNonce(verified.nonce, now, verified.tsMs);
    if (store.isTenantErased(req.tenantIdHash, now)) return signedRefusal(410, "tenant_erased");
    const found = store.highestForOpKeyAndTenant(req.opKey, req.tenantIdHash);
    const bound = found !== undefined && found.runId === req.runId && found.stage === req.stage ? found : undefined;
    // The workspace reported is the answered attempt's own: the bound row's, else the request's.
    const workspace = existsSync(workspaceDirFor(ctx.workspaceRoot, bound ?? req)) ? "present" : "absent";
    if (bound === undefined) {
      return {
        kind: "signed",
        status: 200,
        code: null,
        extra: {
          kind: "not_found",
          runId: req.runId,
          executionEpoch: req.executionEpoch,
          stageAttempt: req.stageAttempt,
          workspace,
        },
      };
    }
    const extra: Record<string, WireScalar> = {
      kind: bound.state === "running" ? "found_running" : "found_completed",
      runId: req.runId,
      executionEpoch: bound.executionEpoch,
      stageAttempt: bound.stageAttempt,
    };
    if (bound.state === "completed" && bound.outcome !== null) {
      extra["outcome"] = bound.outcome;
      if (bound.outcome === "succeeded" && bound.headSha !== null) extra["headSha"] = bound.headSha;
      if (bound.outcome === "failed" && bound.reason !== null) extra["reason"] = bound.reason;
    }
    extra["workspace"] = workspace;
    return { kind: "signed", status: 200, code: null, extra };
  });
}
