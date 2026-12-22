/**
 * `POST /v1/dispatch` (ADR-352 D5 wire table, D7, D11, D13; plan "Dispatch decision order").
 *
 * Order: envelope parse (closed key set and the F21 identifier validator; malformed is the
 * unsigned `400 invalid_envelope` before any write), `410 tenant_erased`,
 * `422 tenant_not_admitted`, `400 stage_timeout_exceeds_runner_cap`, then the `ops` checks
 * (one opKey per `(runId, stage)`, `409 stale_execution_epoch`, `409 duplicate_in_flight` with
 * the stored-callback re-send, `409 attempt_in_flight`), then `429 runner_busy`, then the `202`
 * transaction and the stage start.
 *
 * All awaits (signature verification, the two hashes) happen before {@link decideDispatch},
 * which runs the reads and the accept writes in one synchronous `BEGIN IMMEDIATE` block, so a
 * purge cannot commit between a check and the insert. Signed refusals record the request nonce
 * and nothing else; unsigned refusals write nothing.
 */

import { projectIdHash, tenantIdHash } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import {
  RUNNER_MAX_TIMEOUT_MS,
  WIRE_HEADERS,
  parseDispatchRequest,
  type DispatchRequest,
  type ParseResult,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { RUNNER_BUSY_RETRY_AFTER_SEC, admissionSnapshot, isTenantAdmitted } from "./admission.ts";
import {
  signedRefusal,
  unsignedRefusal,
  type RouteContext,
  type RouteOutcome,
  type VerifiedRequest,
} from "./request-auth.ts";
import type { OpsRow } from "./store.ts";

/** A dispatch body parsed and hashed before the synchronous decision. */
export interface PreparedDispatch {
  readonly parsed: ParseResult<DispatchRequest>;
  readonly tenantIdHash: string | null;
  readonly projectIdHash: string | null;
}

/**
 * Parses the verified body and computes the tenant and project hashes (the last awaits before
 * the decision block). Never responds; a parse failure is answered by {@link decideDispatch}
 * after the fresh-store and nonce steps.
 */
export async function prepareDispatch(json: unknown, verified: VerifiedRequest): Promise<PreparedDispatch> {
  const parsed = parseDispatchRequest(json, { opKey: verified.opKeyHeader, executionEpoch: verified.executionEpochHeader });
  if (!parsed.ok) return { parsed, tenantIdHash: null, projectIdHash: null };
  return {
    parsed,
    tenantIdHash: await tenantIdHash(parsed.value.tenantId),
    projectIdHash: await projectIdHash(parsed.value.projectId),
  };
}

function compareAttempt(a: { executionEpoch: number; stageAttempt: number }, b: { executionEpoch: number; stageAttempt: number }): number {
  return a.executionEpoch !== b.executionEpoch ? a.executionEpoch - b.executionEpoch : a.stageAttempt - b.stageAttempt;
}

/**
 * The synchronous dispatch decision and, on accept, the transaction plus the stage start.
 *
 * @param ctx - Store, clock, stage runner and deliveries.
 * @param verified - The verified request (its nonce is recorded on every signed answer).
 * @param prepared - From {@link prepareDispatch}.
 * @returns The answer to send.
 * @throws `NonceReplayError` / `ConstraintViolationError` from the store; the server maps them.
 */
export function decideDispatch(ctx: RouteContext, verified: VerifiedRequest, prepared: PreparedDispatch): RouteOutcome {
  const { parsed } = prepared;
  if (!parsed.ok || prepared.tenantIdHash === null || prepared.projectIdHash === null) {
    return unsignedRefusal(400, "invalid_envelope");
  }
  const req = parsed.value;
  const tenantHash = prepared.tenantIdHash;
  const projectHash = prepared.projectIdHash;
  const { store, clock } = ctx;
  const now = clock.now();
  const after: { accepted: OpsRow | null; resend: OpsRow | null } = { accepted: null, resend: null };

  const outcome = store.transaction((): RouteOutcome => {
    const recordNonce = (): void => store.insertNonce(verified.nonce, now, verified.tsMs);
    if (store.isTenantErased(tenantHash, now)) {
      recordNonce();
      return signedRefusal(410, "tenant_erased");
    }
    if (!isTenantAdmitted(req.tenantId)) {
      recordNonce();
      return signedRefusal(422, "tenant_not_admitted");
    }
    if (req.timeoutMs > RUNNER_MAX_TIMEOUT_MS) {
      recordNonce();
      return signedRefusal(400, "stage_timeout_exceeds_runner_cap");
    }
    // One opKey per (runId, stage): a row in any state under another opKey refuses this one.
    if (store.hasOtherOpKeyForRunStage(req.runId, req.stage, req.opKey)) {
      return unsignedRefusal(400, "invalid_envelope");
    }
    const rows = store.rowsForOpKey(req.opKey);
    const mine = rows.filter((r) => r.tenantIdHash === tenantHash && r.runId === req.runId && r.stage === req.stage);
    if (mine.length !== rows.length) {
      // The opKey is bound to another tenant, run or stage: never reveal or reuse it.
      return unsignedRefusal(400, "invalid_envelope");
    }
    if (rows.some((r) => compareAttempt(r, req) > 0)) {
      recordNonce();
      return signedRefusal(409, "stale_execution_epoch");
    }
    const exact = rows.find((r) => compareAttempt(r, req) === 0);
    if (exact !== undefined) {
      recordNonce();
      if (exact.state === "completed" && store.requeueCallback(exact)) {
        after.resend = store.getOps(exact) ?? null;
      }
      return signedRefusal(409, "duplicate_in_flight");
    }
    if (rows.some((r) => r.state === "running")) {
      recordNonce();
      return signedRefusal(409, "attempt_in_flight");
    }
    if (admissionSnapshot(store).full) {
      return unsignedRefusal(429, "runner_busy", { [WIRE_HEADERS.retryAfter]: String(RUNNER_BUSY_RETRY_AFTER_SEC) });
    }
    store.insertRunning({
      opKey: req.opKey,
      executionEpoch: req.executionEpoch,
      stageAttempt: req.stageAttempt,
      runId: req.runId,
      stage: req.stage,
      projectIdHash: projectHash,
      tenantIdHash: tenantHash,
      deadlineMs: now + req.timeoutMs,
      createdMs: now,
    });
    ctx.faults?.afterOpsInsert?.();
    recordNonce();
    after.accepted = store.getOps(req) ?? null;
    return { kind: "signed", status: 202, code: null, extra: {} };
  });

  // Same synchronous block as the commit: register the stage controller / the re-send delivery.
  if (after.accepted !== null) ctx.stages.launch(after.accepted);
  if (after.resend !== null) ctx.deliveries.enqueue(after.resend);
  return outcome;
}
