/**
 * Startup recovery (ADR-352 D7; plan "Request invariants"). Runs synchronously inside the
 * store open (`ensureStore()`), before anything else uses that store: before `listen()` when the
 * volume is mounted at start, else lazily on the first request or `/health` poll after the LUKS
 * mount appears (`factory-runner.service` only `Wants=` the LUKS unit). Each open, including a
 * reopen after a remount, runs it again:
 *
 * - every row still `running` (a stage the previous process never finished) moves through
 *   `completeIfRunning(failed, runner_restart_aborted)`, loses its workspace and gets its
 *   signed failure callback queued;
 * - every `pending` callback resumes, except one whose delivery deadline (stage deadline plus
 *   15 minutes) has passed, which moves to `abandoned` at once with `callback_abandoned`.
 */

import { CALLBACK_DEADLINE_GRACE_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { LogFn } from "./log.ts";
import { removeWorkspace, workspaceDirFor, type Clock } from "./stage-runner.ts";
import type { OpsRow, RunnerStore } from "./store.ts";

/** What recovery did. */
export interface RecoveryResult {
  readonly aborted: number;
  readonly resumed: number;
  readonly abandoned: number;
}

/**
 * Runs startup recovery synchronously.
 *
 * @param deps.enqueue - Registers a callback delivery (it starts in this tick).
 */
export function recoverOnStartup(deps: {
  readonly store: RunnerStore;
  readonly clock: Clock;
  readonly workspaceRoot: string;
  readonly log: LogFn;
  readonly enqueue: (row: OpsRow) => void;
}): RecoveryResult {
  const { store, clock, workspaceRoot, log } = deps;
  const now = clock.now();
  let aborted = 0;
  for (const row of store.runningRows()) {
    const changed = store.transaction(() =>
      store.completeIfRunning(row, { outcome: "failed", reason: "runner_restart_aborted" }, now),
    );
    removeWorkspace(workspaceDirFor(workspaceRoot, row));
    if (!changed) continue;
    aborted += 1;
    log({ event: "stage_completed", reason: "runner_restart_aborted", opKey: row.opKey, runId: row.runId, tenantIdHash: row.tenantIdHash });
  }
  let resumed = 0;
  let abandoned = 0;
  for (const row of store.pendingCallbackRows()) {
    if (now >= row.deadlineMs + CALLBACK_DEADLINE_GRACE_MS) {
      if (store.transaction(() => store.settleCallback(row, "abandoned"))) {
        abandoned += 1;
        log({ event: "callback_abandoned", reason: "deadline_passed", opKey: row.opKey, runId: row.runId, tenantIdHash: row.tenantIdHash });
      }
      continue;
    }
    resumed += 1;
    deps.enqueue(row);
  }
  return { aborted, resumed, abandoned };
}
