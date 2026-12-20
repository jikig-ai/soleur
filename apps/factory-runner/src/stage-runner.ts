/**
 * Stage execution (ADR-352 D1, D7, D11; plan "Request invariants"). A stage's
 * `AbortController` is registered in the same synchronous block as the accept commit, and
 * `runStage` checks `signal.aborted` before it creates the workspace. A stage is killed at
 * `deadline - 60 s` (`timeoutMs - 60 s` after accept) and completes `failed` / `timeout`. Every
 * terminal write goes through `store.completeIfRunning()`; a callback is queued only when that
 * changed exactly one row. The stage Map stores `tenantIdHash`, so purge can abort a tenant's
 * stages without any raw id.
 */

import { createHash } from "node:crypto";
import { mkdirSync, rmSync } from "node:fs";
import { rm } from "node:fs/promises";
import { join } from "node:path";

import { HEAD_SHA_RE, STAGE_KILL_MARGIN_MS } from "../../factory-orchestrator/contract/runner-wire.ts";
import type { StageEngine } from "./engine/stage-engine.ts";
import type { LogFn } from "./log.ts";
import type { OpsKey, OpsRow, RunnerStore, TerminalWrite } from "./store.ts";

/** Time and one-shot timers, injectable for fake-clock tests. */
export interface Clock {
  now(): number;
  /** Schedules `fn` after `ms`; returns a cancel function. */
  setTimeout(fn: () => void, ms: number): () => void;
}

/** The real clock. Stage kill timers are unref'd so they never hold the process open. */
export const systemClock: Clock = {
  now: () => Date.now(),
  setTimeout: (fn, ms) => {
    const handle = setTimeout(fn, ms);
    handle.unref();
    return () => clearTimeout(handle);
  },
};

/** Every abort cause a stage controller is given. */
export const ABORT_CAUSES = ["timeout", "purge", "shutdown", "callback_terminal"] as const;

/** Why a stage was aborted; only `timeout` writes a terminal row from the stage itself. */
export type AbortCause = (typeof ABORT_CAUSES)[number];

/** The typed abort cause of an aborted signal, or `null` when it is not aborted or not ours. */
export function abortCauseOf(signal: AbortSignal): AbortCause | null {
  if (!signal.aborted) return null;
  const reason: unknown = signal.reason;
  return ABORT_CAUSES.find((c) => c === reason) ?? null;
}

/**
 * The workspace directory of one stage attempt: `<workspaceRoot>/<sha256(opsKeyId(key))>`. The
 * hash keeps the caller-chosen opKey out of the filesystem namespace, and keying on the full
 * `(opKey, executionEpoch, stageAttempt)` keeps a late attempt N from touching attempt N+1's
 * directory.
 */
export function workspaceDirFor(workspaceRoot: string, key: OpsKey): string {
  return join(workspaceRoot, workspaceNameFor(key));
}

/** The directory name of one attempt's workspace (64 lowercase hex characters). */
export function workspaceNameFor(key: OpsKey): string {
  return createHash("sha256").update(opsKeyId(key), "utf8").digest("hex");
}

/** The Map key of an ops primary key. */
export function opsKeyId(key: OpsKey): string {
  return `${key.executionEpoch}\u0000${key.stageAttempt}\u0000${key.opKey}`;
}

/**
 * Removes a workspace directory synchronously. Kept for the paths whose contract is synchronous
 * (the sweeper pass and startup recovery inside the store open); per-stage paths use
 * {@link removeWorkspaceAsync} so a large checkout does not block the event loop.
 *
 * @returns `true` when something was removed.
 */
export function removeWorkspace(dir: string): boolean {
  try {
    rmSync(dir, { recursive: true, force: false, maxRetries: 2 });
    return true;
  } catch {
    try {
      rmSync(dir, { recursive: true, force: true });
    } catch {
      // the sweeper's no-running-row rule removes any leftover
    }
    return false;
  }
}

/**
 * Removes a workspace directory off the event loop (`fs.promises.rm`), with the same fallback.
 *
 * @returns `true` when something was removed.
 */
export async function removeWorkspaceAsync(dir: string): Promise<boolean> {
  try {
    await rm(dir, { recursive: true, force: false, maxRetries: 2 });
    return true;
  } catch {
    try {
      await rm(dir, { recursive: true, force: true });
    } catch {
      // the sweeper's no-running-row rule removes any leftover
    }
    return false;
  }
}

interface StageEntry {
  readonly key: OpsKey;
  readonly tenantIdHash: string;
  readonly controller: AbortController;
  done: Promise<void>;
}

/** Dependencies of the {@link StageRunner}. */
export interface StageRunnerDeps {
  readonly store: () => RunnerStore | null;
  readonly engine: StageEngine;
  readonly clock: Clock;
  readonly workspaceRoot: string;
  readonly log: LogFn;
  /** Queues the terminal callback of a row that `completeIfRunning` just completed. */
  readonly onCompleted: (row: OpsRow) => void;
}

/** Owns every running stage of this process. */
export class StageRunner {
  private readonly deps: StageRunnerDeps;
  private readonly stages = new Map<string, StageEntry>();

  constructor(deps: StageRunnerDeps) {
    this.deps = deps;
  }

  /** Number of in-process stages. */
  get size(): number {
    return this.stages.size;
  }

  /** Whether the stage of `key` is in process. */
  has(key: OpsKey): boolean {
    return this.stages.has(opsKeyId(key));
  }

  /**
   * Registers the stage's controller and starts it. Call in the same synchronous block as the
   * accept commit. Rejections are handled (`markFailedAndLog`), so nothing is left unhandled.
   */
  launch(row: OpsRow): void {
    const controller = new AbortController();
    const entry: StageEntry = { key: row, tenantIdHash: row.tenantIdHash, controller, done: Promise.resolve() };
    this.stages.set(opsKeyId(row), entry);
    entry.done = this.runStage(entry, row).catch((err: unknown) => this.markFailedAndLog(row, err));
  }

  /** Aborts one stage; returns its settle promise (resolved when none runs). */
  abortKey(key: OpsKey, cause: AbortCause): Promise<void> {
    const entry = this.stages.get(opsKeyId(key));
    if (entry === undefined) return Promise.resolve();
    entry.controller.abort(cause);
    return entry.done;
  }

  /** Aborts every stage of a tenant hash in this tick; returns their settle promises. */
  abortTenant(tenantIdHash: string, cause: AbortCause): Promise<void>[] {
    const out: Promise<void>[] = [];
    for (const entry of this.stages.values()) {
      if (entry.tenantIdHash === tenantIdHash) {
        entry.controller.abort(cause);
        out.push(entry.done);
      }
    }
    return out;
  }

  /** Aborts every stage (shutdown) and resolves once all have settled. */
  async abortAll(cause: AbortCause): Promise<void> {
    const dones: Promise<void>[] = [];
    for (const entry of this.stages.values()) {
      entry.controller.abort(cause);
      dones.push(entry.done);
    }
    await Promise.allSettled(dones);
  }

  private terminalForAbort(cause: AbortCause | null): TerminalWrite | null {
    return cause === "timeout" ? { outcome: "failed", reason: "timeout" } : null;
  }

  private async runStage(entry: StageEntry, row: OpsRow): Promise<void> {
    const { clock, engine, workspaceRoot } = this.deps;
    const { signal } = entry.controller;
    const workspaceDir = workspaceDirFor(workspaceRoot, row);
    let cancelKill: (() => void) | null = null;
    try {
      if (signal.aborted) return;
      mkdirSync(workspaceDir, { recursive: true, mode: 0o700 });
      const killInMs = Math.max(0, row.deadlineMs - STAGE_KILL_MARGIN_MS - clock.now());
      cancelKill = clock.setTimeout(() => entry.controller.abort("timeout"), killInMs);
      let terminal: TerminalWrite | null;
      try {
        const result = await engine.run({ opKey: row.opKey, workspaceDir, signal });
        if (signal.aborted) {
          terminal = this.terminalForAbort(abortCauseOf(signal));
        } else if (HEAD_SHA_RE.test(result.headSha)) {
          terminal = { outcome: "succeeded", headSha: result.headSha };
        } else {
          terminal = { outcome: "failed", reason: "stage_error" };
        }
      } catch {
        terminal = signal.aborted ? this.terminalForAbort(abortCauseOf(signal)) : { outcome: "failed", reason: "stage_error" };
      }
      if (terminal !== null) this.finish(row, terminal);
    } finally {
      if (cancelKill !== null) cancelKill();
      // Purge owns the workspace removal of a purged stage, so its count is real.
      if (abortCauseOf(signal) !== "purge") await removeWorkspaceAsync(workspaceDir);
      this.stages.delete(opsKeyId(row));
    }
  }

  private finish(row: OpsRow, terminal: TerminalWrite): void {
    const store = this.deps.store();
    if (store === null) return;
    if (!store.completeIfRunning(row, terminal, this.deps.clock.now())) return;
    this.deps.log({
      event: "stage_completed",
      reason: terminal.outcome === "succeeded" ? "succeeded" : terminal.reason,
      opKey: row.opKey,
      runId: row.runId,
      tenantIdHash: row.tenantIdHash,
    });
    const completed = store.getOps(row);
    if (completed !== undefined) this.deps.onCompleted(completed);
  }

  /** Last-resort handler for a stage promise that rejected outside its own try blocks. */
  private markFailedAndLog(row: OpsRow, err: unknown): void {
    const name = err instanceof Error ? err.name : "unknown";
    this.deps.log({ event: "invariant_violation", reason: `stage_${name}`.slice(0, 64), opKey: row.opKey, runId: row.runId });
    try {
      this.finish(row, { outcome: "failed", reason: "stage_error" });
    } catch {
      // the store is unusable; startup recovery converts the row
    }
  }
}
