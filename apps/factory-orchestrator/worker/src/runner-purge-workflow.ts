/**
 * ADR-352 D9 / F6 / F19: the runner purge Workflow (`RunnerPurgeWorkflow`, binding
 * `RUNNER_PURGE_WORKFLOW`, Cloudflare workflow `soleur-factory-runner-purge-staging`).
 *
 * The erase handler (`index.ts`) creates one instance `purge-<tenantIdHash>` right after
 * `installTenantTombstone`, whenever a runner purge config resolves, regardless of dispatch
 * mode. Instance params are exactly `{ tenantIdHash, deadlineMs }` and every step result
 * carries the hash only: Cloudflare keeps params and step results after completion, so a raw
 * tenant id there would be a new store of it after erasure.
 *
 * The Workflow calls the signed `/v1/purge` (a verified signed 200 is the only
 * acknowledgement), retrying from 30 s doubling to a 30 min cap within the deadline, and stops
 * once the tombstone is absent or expired so a late retry cannot re-create a swept runner row.
 * It writes the receipt `v1/erased-tenants/<hash>.runner-receipt.json` and emits
 * `runner_purge_acknowledged` or `runner_purge_unacknowledged`. The instance's own result and the
 * stored one can differ: the receipt keeps an acknowledgement within its erasure cycle, and an
 * acknowledged purge that started before the current erase is never stored as an acknowledgement: the
 * instance then purges again within its deadline.
 *
 * An acknowledged instance emits the event of the receipt as stored. An instance that gives up always
 * emits `runner_purge_unacknowledged`; `storedResult` says what the receipt reads. The final catch
 * emits it without `storedResult`. An unacknowledged receipt can be interim while the instance retries.
 */

import {
  PURGE_RESCHEDULE_CAP,
  PURGE_RETRY_INITIAL_MS,
  PURGE_RETRY_MAX_MS,
  PURGE_WORKFLOW_DEADLINE_MS,
  isSha256Hex,
} from "../../contract/runner-wire.ts";
import { GuardRefusalError, isRecord, type TelemetrySink } from "./contracts.ts";
import type { RunnerPurgeCallResult, RunnerPurgeClient } from "./runner-tunnel-bridge.ts";
import type { WorkflowStepPort } from "./workflow.ts";

/** The instance params: exactly these two keys (F19). */
export interface RunnerPurgeParams {
  readonly tenantIdHash: string;
  /** Absolute epoch ms after which the Workflow stops retrying (23 h 30 min from creation). */
  readonly deadlineMs: number;
}

/** The instance output (hash-free). */
export interface RunnerPurgeResult {
  readonly result: "runner-acknowledged" | "runner-unacknowledged";
  readonly attempts: number;
}

/** The base instance id for a tenant hash. */
export function runnerPurgeInstanceId(tenantIdHash: string, reschedule = 0): string {
  return reschedule === 0 ? `purge-${tenantIdHash}` : `purge-${tenantIdHash}-r${reschedule}`;
}

/** The backoff before retry `k` (1-based): 30 s doubling to the 30 min cap. */
export function runnerPurgeBackoffMs(k: number): number {
  return Math.min(PURGE_RETRY_MAX_MS, PURGE_RETRY_INITIAL_MS * 2 ** Math.min(k - 1, 16));
}

/** Validates the instance params: exactly `{ tenantIdHash, deadlineMs }`. */
export function parseRunnerPurgeParams(raw: unknown): RunnerPurgeParams {
  if (!isRecord(raw)) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "Runner purge params must be an object");
  }
  const keys = Object.keys(raw).sort();
  if (keys.length !== 2 || keys[0] !== "deadlineMs" || keys[1] !== "tenantIdHash") {
    throw new GuardRefusalError("invalid_envelope_value", 400, "Runner purge params must be exactly tenantIdHash and deadlineMs");
  }
  const tenantIdHash = raw["tenantIdHash"];
  const deadlineMs = raw["deadlineMs"];
  if (!isSha256Hex(tenantIdHash)) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "tenantIdHash must be 64 lowercase hex", { field: "tenantIdHash" });
  }
  if (typeof deadlineMs !== "number" || !Number.isSafeInteger(deadlineMs) || deadlineMs <= 0) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "deadlineMs must be a positive integer", { field: "deadlineMs" });
  }
  return { tenantIdHash, deadlineMs };
}

type TombstoneCheck = "erased" | "absent" | "error";

/** What the receipt reads after a write; it can be the receipt of another instance. */
interface StoredReceipt {
  readonly result: RunnerPurgeResult["result"];
  readonly attempts: number;
  readonly lastAt: string;
}

/** The runner purge Workflow body (the Cloudflare entrypoint is `RunnerPurgeWorkflowEntrypoint`). */
export class RunnerPurgeWorkflow {
  private readonly purgeClient: RunnerPurgeClient | undefined;
  private readonly isTenantErasedByHash: (tenantIdHash: string) => Promise<boolean>;
  private readonly writeReceipt: (input: {
    readonly tenantIdHash: string;
    readonly result: RunnerPurgeResult["result"];
    readonly attempts: number;
    readonly firstAtIso: string;
    /** Start of the last purge attempt, or `firstAtIso` when none ran. */
    readonly lastAtIso: string;
  }) => Promise<StoredReceipt>;
  private readonly telemetry: TelemetrySink;
  private readonly nowMs: () => number;
  private readonly unconfiguredReason: string;

  constructor(deps: {
    /** `undefined` when no purge config resolves; every attempt is then unacknowledged. */
    readonly purgeClient: RunnerPurgeClient | undefined;
    readonly isTenantErasedByHash: (tenantIdHash: string) => Promise<boolean>;
    readonly writeReceipt: RunnerPurgeWorkflow["writeReceipt"];
    readonly telemetry: TelemetrySink;
    readonly nowMs?: () => number;
    readonly unconfiguredReason?: string;
  }) {
    this.purgeClient = deps.purgeClient;
    this.isTenantErasedByHash = deps.isTenantErasedByHash;
    this.writeReceipt = deps.writeReceipt;
    this.telemetry = deps.telemetry;
    this.nowMs = deps.nowMs ?? (() => Date.now());
    this.unconfiguredReason = deps.unconfiguredReason ?? "purge_config_unresolved";
  }

  async run(rawParams: unknown, step: WorkflowStepPort): Promise<RunnerPurgeResult> {
    let attempts = 0;
    let tenantIdHash: string | undefined;
    let instanceResult: RunnerPurgeResult["result"] | undefined;
    try {
      const params = parseRunnerPurgeParams(rawParams);
      tenantIdHash = params.tenantIdHash;
      const firstAtIso = await step.do("purge-start", async () => new Date(this.nowMs()).toISOString());
      const firstAtMs = Date.parse(firstAtIso);
      let lastAtIso = firstAtIso;
      let sleptMs = 0;
      let lastReason = "purge_not_attempted";
      for (let i = 1; ; i += 1) {
        const tombstone = await step.do<TombstoneCheck>(`purge-tombstone-check-${i}`, async () => {
          try {
            return (await this.isTenantErasedByHash(params.tenantIdHash)) ? "erased" : "absent";
          } catch {
            return "error";
          }
        });
        if (tombstone === "absent") {
          // The tombstone expired or was never written: purging now could re-create a swept row.
          lastReason = "tombstone_absent";
          break;
        }
        attempts = i;
        const { outcome, startedAtIso } = await step.do(`purge-attempt-${i}`, async () => {
          // Taken before the call: an erase that lands while the purge is on the wire is not covered by it.
          const startedAt = new Date(this.nowMs()).toISOString();
          return { outcome: await this.attempt(params.tenantIdHash), startedAtIso: startedAt };
        });
        lastAtIso = startedAtIso;
        if (outcome.kind === "acknowledged") {
          instanceResult = "runner-acknowledged";
          // One step per attempt: step results are memoized by name.
          const stored = await this.finish(step, `purge-receipt-${i}`, params.tenantIdHash, instanceResult, attempts, firstAtIso, lastAtIso);
          if (stored.result === "runner-acknowledged") {
            this.telemetry.emit({
              event: "runner_purge_acknowledged",
              level: "info",
              reason: "runner_purge_acknowledged",
              surface: "runner_purge",
              extra:
                stored.lastAt === lastAtIso
                  ? {
                      tenantIdHash: params.tenantIdHash,
                      attempts,
                      erasedOps: outcome.erasedOps,
                      workspacesDeleted: outcome.workspacesDeleted,
                    }
                  : // Another instance wrote this receipt, so this purge's counts do not describe it.
                    { tenantIdHash: params.tenantIdHash, attempts: stored.attempts, receipt: "earlier" },
            });
            return { result: instanceResult, attempts };
          }
          // Purge again: scheduleRunnerPurge counts this live instance as scheduled, so the newer
          // erase may have started no purge of its own.
          instanceResult = undefined;
          lastReason = "acknowledged_before_erase";
        } else {
          lastReason = outcome.reason;
        }
        const backoffMs = runnerPurgeBackoffMs(i);
        // Replay-stable deadline: memoized start plus the loop's own sleeps.
        if (firstAtMs + sleptMs + backoffMs > params.deadlineMs) {
          if (outcome.kind !== "acknowledged") lastReason = `deadline_exceeded:${lastReason}`;
          break;
        }
        await step.sleep(`purge-backoff-${i}`, backoffMs);
        sleptMs += backoffMs;
      }
      instanceResult = "runner-unacknowledged";
      const stored = await this.finish(step, "purge-receipt", params.tenantIdHash, instanceResult, attempts, firstAtIso, lastAtIso);
      this.telemetry.emit({
        event: "runner_purge_unacknowledged",
        level: "error",
        reason: lastReason.startsWith("deadline_exceeded") ? "deadline_exceeded" : lastReason,
        surface: "runner_purge",
        extra: { tenantIdHash: params.tenantIdHash, attempts, storedResult: stored.result },
      });
      return { result: instanceResult, attempts };
    } catch (err) {
      // Final catch: an instance that throws is never silent.
      this.telemetry.emit({
        event: "runner_purge_unacknowledged",
        level: "error",
        reason: err instanceof GuardRefusalError ? err.reason : "purge_workflow_threw",
        surface: "runner_purge",
        extra: {
          attempts,
          errName: err instanceof Error ? err.name : typeof err,
          ...(tenantIdHash !== undefined ? { tenantIdHash } : {}),
          ...(instanceResult !== undefined ? { instanceResult } : {}),
        },
      });
      throw err;
    }
  }

  private async attempt(tenantIdHash: string): Promise<RunnerPurgeCallResult> {
    if (this.purgeClient === undefined) {
      return { kind: "unacknowledged", reason: this.unconfiguredReason };
    }
    try {
      return await this.purgeClient.purge(tenantIdHash);
    } catch {
      return { kind: "unacknowledged", reason: "purge_call_threw" };
    }
  }

  /** Writes the receipt in the named step and returns what is stored afterwards. */
  private async finish(
    step: WorkflowStepPort,
    stepName: string,
    tenantIdHash: string,
    result: RunnerPurgeResult["result"],
    attempts: number,
    firstAtIso: string,
    lastAtIso: string,
  ): Promise<StoredReceipt> {
    return step.do(stepName, async () => {
      const stored = await this.writeReceipt({ tenantIdHash, result, attempts, firstAtIso, lastAtIso });
      return { result: stored.result, attempts: stored.attempts, lastAt: stored.lastAt };
    });
  }
}

/** The subset of a Cloudflare Workflow binding the erase handler uses to schedule a purge. */
export interface RunnerPurgeBindingPort {
  create(options: { readonly id: string; readonly params: RunnerPurgeParams }): Promise<unknown>;
  get(id: string): Promise<{ status(): Promise<{ readonly status: string }> }>;
}

/** Result of {@link scheduleRunnerPurge}. */
export type RunnerPurgeScheduleResult =
  | { readonly ok: true; readonly instanceId: string; readonly created: boolean }
  | { readonly ok: true; readonly instanceId: null; readonly created: false; readonly exhausted: true }
  | { readonly ok: false; readonly cause: string; readonly errName: string };

const LIVE_INSTANCE_STATUSES: ReadonlySet<string> = new Set([
  "queued",
  "running",
  "waiting",
  "paused",
  "waitingForPause",
]);

function errorText(err: unknown): string {
  return err instanceof Error ? `${err.name} ${err.message}` : String(err);
}

function isAlreadyExists(err: unknown): boolean {
  return /already[\s_-]?exists/i.test(errorText(err));
}

function isNotFound(err: unknown): boolean {
  return /not[\s_-]?found/i.test(errorText(err));
}

/**
 * Creates `purge-<hash>` (F6). On "already exists" it checks that instance and then probes
 * `purge-<hash>-r1` .. `-r5` in order: a live instance (queued, running, waiting or paused)
 * counts as scheduled, and the first id that does not exist is created. `n` is never derived
 * from receipt counters, which race. Once `-r5` is used up it emits
 * `runner_purge_unacknowledged` and reports `exhausted` (the erase itself continues). Any other
 * create or status failure is `ok: false` (the caller answers `art17_purge_incomplete` 503,
 * phase `runner_purge_schedule`). Params carry the hash only.
 */
export async function scheduleRunnerPurge(input: {
  readonly binding: RunnerPurgeBindingPort;
  readonly tenantIdHash: string;
  readonly nowMs: number;
  readonly telemetry: TelemetrySink;
}): Promise<RunnerPurgeScheduleResult> {
  const fail = (cause: string, err: unknown): RunnerPurgeScheduleResult => ({
    ok: false,
    cause,
    errName: err instanceof Error ? err.name : typeof err,
  });
  if (!isSha256Hex(input.tenantIdHash)) {
    return { ok: false, cause: "invalid_tenant_id_hash", errName: "TypeError" };
  }
  for (let n = 0; n <= PURGE_RESCHEDULE_CAP; n += 1) {
    const id = runnerPurgeInstanceId(input.tenantIdHash, n);
    if (n > 0) {
      // Probe before create: a live instance counts as scheduled.
      let status: string | null = null;
      try {
        status = (await (await input.binding.get(id)).status()).status;
      } catch (err) {
        if (!isNotFound(err)) return fail("runner_purge_status_failed", err);
      }
      if (status !== null) {
        if (LIVE_INSTANCE_STATUSES.has(status)) return { ok: true, instanceId: id, created: false };
        continue;
      }
    }
    try {
      await input.binding.create({
        id,
        params: { tenantIdHash: input.tenantIdHash, deadlineMs: input.nowMs + PURGE_WORKFLOW_DEADLINE_MS },
      });
      return { ok: true, instanceId: id, created: true };
    } catch (err) {
      if (!isAlreadyExists(err)) return fail("runner_purge_create_failed", err);
      if (n === 0) {
        try {
          const status = (await (await input.binding.get(id)).status()).status;
          if (LIVE_INSTANCE_STATUSES.has(status)) return { ok: true, instanceId: id, created: false };
        } catch (statusErr) {
          if (!isNotFound(statusErr)) return fail("runner_purge_status_failed", statusErr);
        }
      }
    }
  }
  input.telemetry.emit({
    event: "runner_purge_unacknowledged",
    level: "error",
    reason: "reschedule_cap_exhausted",
    surface: "runner_purge",
    extra: { tenantIdHash: input.tenantIdHash },
  });
  return { ok: true, instanceId: null, created: false, exhausted: true };
}
