/**
 * `POST /v1/purge` (ADR-352 D10, F19; plan FR-12 and "Request invariants"). Idempotent, keyed
 * by `tenantIdHash` only, exempt from the fresh-store refusal (D6). Fixed order:
 *
 * 1. One synchronous `BEGIN IMMEDIATE` block records the nonce, writes the `erased_tenants` row
 *    (the first expiry stands; only an expired, unswept row is renewed), selects the tenant's
 *    running keys, deletes all its `ops` rows and commits; then a WAL checkpoint.
 * 2. In the same tick every stage and delivery of the hash is aborted.
 * 3. After the engines settle (bounded at about 10 s), the workspaces are removed outside any
 *    transaction; the sweeper's no-running-row rule removes any leftover.
 * 4. The signed 200 carries the real `workspacesDeleted` count.
 */

import { existsSync } from "node:fs";

import {
  PURGE_ENGINE_SETTLE_MS,
  PURGE_EXECUTION_EPOCH,
  parsePurgeRequest,
  purgeOpKey,
  type ParseResult,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { unsignedRefusal, type RouteContext, type RouteOutcome, type VerifiedRequest } from "./request-auth.ts";
import { removeWorkspaceAsync, workspaceDirFor } from "./stage-runner.ts";
import type { OpsKey } from "./store.ts";

/**
 * Parses a verified purge body and binds it to the canonical opKey and epoch the signature
 * covered (`purge:<tenantIdHash>`, `0`).
 */
export function preparePurge(json: unknown, verified: VerifiedRequest): ParseResult<{ readonly tenantIdHash: string }> {
  const parsed = parsePurgeRequest(json);
  if (!parsed.ok) return parsed;
  if (verified.opKey !== purgeOpKey(parsed.value.tenantIdHash) || verified.executionEpoch !== PURGE_EXECUTION_EPOCH) {
    return { ok: false, code: "header_mismatch" };
  }
  return parsed;
}

/** Step 1 result, decided synchronously. */
export interface PurgeCommit {
  readonly tenantIdHash: string;
  readonly erasedOps: number;
  readonly runningKeys: ReadonlyArray<OpsKey>;
  readonly settles: ReadonlyArray<Promise<void>>;
}

/**
 * Steps 1 and 2: the purge transaction and the same-tick aborts. Synchronous.
 *
 * @returns The commit result, or the unsigned refusal for a malformed body.
 */
export function commitPurge(
  ctx: RouteContext,
  verified: VerifiedRequest,
  parsed: ParseResult<{ readonly tenantIdHash: string }>,
): { readonly ok: true; readonly commit: PurgeCommit } | { readonly ok: false; readonly outcome: RouteOutcome } {
  if (!parsed.ok) return { ok: false, outcome: unsignedRefusal(400, "invalid_envelope") };
  const hash = parsed.value.tenantIdHash;
  const { store, clock } = ctx;
  const now = clock.now();
  const { erasedOps, runningKeys } = store.transaction(() => {
    store.insertNonce(verified.nonce, now, verified.tsMs);
    store.recordErasedTenant(hash, now);
    const running = store.runningForTenant(hash).map((r): OpsKey => ({ opKey: r.opKey, executionEpoch: r.executionEpoch, stageAttempt: r.stageAttempt }));
    const deleted = store.deleteOpsForTenant(hash);
    return { erasedOps: deleted, runningKeys: running };
  });
  store.checkpoint();
  const settles = [...ctx.stages.abortTenant(hash, "purge"), ...ctx.deliveries.abortTenant(hash)];
  return { ok: true, commit: { tenantIdHash: hash, erasedOps, runningKeys, settles } };
}

/**
 * Steps 3 and 4: waits for the aborted engines (bounded), removes the workspaces and builds
 * the signed 200.
 *
 * @param settleMs - Upper bound on the wait (default {@link PURGE_ENGINE_SETTLE_MS}).
 */
export async function finishPurge(ctx: RouteContext, commit: PurgeCommit, settleMs: number = PURGE_ENGINE_SETTLE_MS): Promise<RouteOutcome> {
  // Taken before the first await: each purged stage's own `finally` also removes its workspace,
  // and a directory it removed during the settle still counts as deleted by this purge.
  const present = commit.runningKeys.map((key) => workspaceDirFor(ctx.workspaceRoot, key)).filter((dir) => existsSync(dir));
  if (commit.settles.length > 0) {
    const timer: { cancel: (() => void) | null } = { cancel: null };
    const bound = new Promise<void>((resolve) => {
      timer.cancel = ctx.clock.setTimeout(resolve, settleMs);
    });
    await Promise.race([Promise.allSettled(commit.settles), bound]);
    timer.cancel?.();
  }
  let workspacesDeleted = 0;
  for (const dir of present) {
    if (existsSync(dir)) await removeWorkspaceAsync(dir);
    if (!existsSync(dir)) workspacesDeleted += 1;
  }
  return {
    kind: "signed",
    status: 200,
    code: null,
    extra: { tenantIdHash: commit.tenantIdHash, erasedOps: commit.erasedOps, workspacesDeleted },
  };
}
