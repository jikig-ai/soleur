/**
 * The retention sweeper (ADR-352 D11; plan "Request invariants"). Runs at startup and every 15
 * minutes. One pass:
 *
 * 1. Reads the workspace directory FIRST, then synchronously reads the running set from the
 *    stored `op_key` values, then deletes only listed directories outside that set (reading the
 *    running set first would let a dispatch in between lose its live workspace).
 * 2. A `running` row older than 23 h 30 min goes through `completeIfRunning(failed, timeout)`,
 *    its stage is aborted, its workspace removed and its callback queued.
 * 3. Deletes `ops` rows 30 days after completion, nonces once `max(seen_ms, ts_ms) + 600 s` is
 *    strictly past, and expired `erased_tenants` rows, each class in its own short transaction.
 * 4. Checkpoints the WAL (P7) and logs `sweeper_run`.
 */

import { readdirSync } from "node:fs";
import { join } from "node:path";

import { OPS_RETENTION_MS, WORKSPACE_MAX_AGE_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { LogFn } from "./log.ts";
import { removeWorkspaceAsync, workspaceNameFor, type Clock, type StageRunner } from "./stage-runner.ts";
import type { OpsRow, RunnerStore } from "./store.ts";

/** What one pass removed. */
export interface SweepResult {
  readonly workspacesRemoved: number;
  readonly stuckRowsFailed: number;
  readonly opsDeleted: number;
  readonly noncesDeleted: number;
  readonly erasedDeleted: number;
}

/** Dependencies of a sweep pass. */
export interface SweeperDeps {
  readonly store: RunnerStore;
  readonly clock: Clock;
  readonly workspaceRoot: string;
  readonly stages: StageRunner;
  readonly log: LogFn;
  readonly onCompleted: (row: OpsRow) => void;
  /** Test seam: runs between the directory read and the running-set read. */
  readonly betweenReads?: () => void;
}

const WORKSPACE_NAME_RE = /^[0-9a-f]{64}$/;

function listWorkspaces(root: string): string[] {
  try {
    return readdirSync(root, { withFileTypes: true })
      .filter((d) => d.isDirectory() && WORKSPACE_NAME_RE.test(d.name))
      .map((d) => d.name);
  } catch {
    return [];
  }
}

/**
 * Runs one sweep pass. Every store read and write is synchronous, before the first await; only
 * the workspace removals (`fs.promises.rm`) run after, so a large checkout does not block the
 * event loop and the store is never touched after a dropped handle.
 */
export async function sweepOnce(deps: SweeperDeps): Promise<SweepResult> {
  const { store, clock, workspaceRoot, stages, log } = deps;
  const now = clock.now();

  // 2. Stuck rows first, so their workspaces fall outside the running set below.
  let stuckRowsFailed = 0;
  const stuck = store.runningCreatedBefore(now - WORKSPACE_MAX_AGE_MS);
  for (const row of stuck) {
    const changed = store.transaction(() => store.completeIfRunning(row, { outcome: "failed", reason: "timeout" }, now));
    if (!changed) continue;
    stuckRowsFailed += 1;
    void stages.abortKey(row, "timeout");
    log({ event: "stage_completed", reason: "timeout", opKey: row.opKey, runId: row.runId, tenantIdHash: row.tenantIdHash });
    const completed = store.getOps(row);
    if (completed !== undefined) deps.onCompleted(completed);
  }

  // 1. Directory listing first, then the running set, then delete outside the set.
  const listed = listWorkspaces(workspaceRoot);
  deps.betweenReads?.();
  const running = new Set(store.runningKeys().map(workspaceNameFor));
  const orphans = listed.filter((name) => !running.has(name));

  // 3. Retention deletes, one short transaction per class.
  const opsDeleted = store.transaction(() => store.deleteCompletedBefore(now - OPS_RETENTION_MS));
  const noncesDeleted = store.transaction(() => store.pruneNonces(now));
  const erasedDeleted = store.transaction(() => store.deleteExpiredErased(now));

  // 4. Keep swept hashes out of the WAL too.
  store.checkpoint();

  // The removal set was fixed above: a stage launched from here on has a running row and a name
  // outside it.
  let workspacesRemoved = 0;
  for (const name of orphans) {
    if (await removeWorkspaceAsync(join(workspaceRoot, name))) workspacesRemoved += 1;
  }
  log({ event: "sweeper_run", reason: "ok" });
  return { workspacesRemoved, stuckRowsFailed, opsDeleted, noncesDeleted, erasedDeleted };
}
