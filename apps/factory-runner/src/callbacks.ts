/**
 * Stage callback delivery (ADR-352 D2, D5, D7; plan Phase 3 "Outbound callbacks").
 *
 * - The body is rebuilt at send time from the row's columns with `buildSignedBody()`; no
 *   callback blob is stored, so no free-form field reaches disk.
 * - Every send is signed `runner-to-worker` with `CALLBACK_HMAC_SECRET`, a fresh nonce and a
 *   fresh timestamp, and first re-reads its row by primary key, synchronously.
 * - Answers follow the D5 table: 200/202 `delivered`; 409/404/410 abort the attempt if still
 *   running, delete its workspace, `abandoned`; 400/413 `abandoned` plus `callback_rejected`;
 *   401, 503, a transport error and any answer the table does not list (429, other 5xx, a WAF
 *   403, a 3xx) retry with jittered 2-60 s backoff until the stage deadline plus 15 minutes, then
 *   `abandoned`. A callback still pending `CALLBACK_BACKOFF_ESCALATE_AFTER_MS` after its stage
 *   completed keeps doubling its backoff up to `CALLBACK_BACKOFF_PERSISTENT_MAX_MS`, and `callback_retry` is logged
 *   on a delivery's first retry of each reason and every `CALLBACK_RETRY_LOG_EVERY`th of that
 *   reason. Every move to `abandoned` logs `callback_abandoned` with `opKey` and `reason`.
 *   Reason `deadline_passed_unsent` means that this delivery sent nothing: a delivery before a
 *   restart or a re-send may have.
 * - At most `CALLBACK_MAX_IN_FLIGHT` sends run at once; the rest wait in arrival order.
 * - Deliveries live in a Map keyed by the ops primary key, each with its own controller and
 *   `done` promise; purge aborts a tenant's deliveries and shutdown awaits all of them.
 *
 * `postCallback()` is the only outbound network call the runner makes (D1): `node:https` on an
 * `Agent({ minVersion: "TLSv1.3" })`. `node:https` follows no redirect, so a 3xx is unlisted.
 */

import * as https from "node:https";
import { setTimeout as sleepFor } from "node:timers/promises";

import { createCanonicalHmacHeader } from "../../factory-orchestrator/contract/canonical-hmac.ts";
import {
  ADMISSION_CAP,
  CALLBACK_ANSWER_CAP_BYTES,
  CALLBACK_BACKOFF_MAX_MS,
  CALLBACK_BACKOFF_MIN_MS,
  CALLBACK_DEADLINE_GRACE_MS,
  CALLBACK_PATH,
  CALLBACK_SEND_TIMEOUT_MS,
  WIRE_HEADERS,
  buildSignedBody,
  type WireScalar,
} from "../../factory-orchestrator/contract/runner-wire.ts";
import { isAbortError } from "./engine/stage-engine.ts";
import type { LogFn } from "./log.ts";
import type { Clock } from "./stage-runner.ts";
import { opsKeyId } from "./stage-runner.ts";
import type { OpsKey, OpsRow, RunnerStore } from "./store.ts";

/** One outbound callback request. */
export interface CallbackRequest {
  readonly url: string;
  readonly headers: Readonly<Record<string, string>>;
  readonly body: Uint8Array;
  readonly signal: AbortSignal;
}

/** Sends one callback; resolves with the HTTP status or rejects on a transport error. */
export type CallbackTransport = (request: CallbackRequest) => Promise<{ readonly status: number }>;

/** Waits `ms` or rejects with an `AbortError` when `signal` aborts. */
export type Sleep = (ms: number, signal: AbortSignal) => Promise<void>;

/** The real sleep (`node:timers/promises` with `{ signal }`). */
export const systemSleep: Sleep = async (ms, signal) => {
  await sleepFor(ms, undefined, { signal });
};

/** The event type a stage callback carries. */
export const CALLBACK_EVENT_TYPE = "stage.completed";

// Runner-internal tunables: the Worker never reads them, so they stay out of the shared contract.
/**
 * This long after its stage completed, a callback that still fails (a persistent fault such as a
 * credential drift, not a blip) keeps doubling its backoff past 60 s up to
 * `CALLBACK_BACKOFF_PERSISTENT_MAX_MS`. The D5 deadline is unchanged.
 */
export const CALLBACK_BACKOFF_ESCALATE_AFTER_MS = 900_000;

/** Backoff ceiling once `CALLBACK_BACKOFF_ESCALATE_AFTER_MS` has passed since the stage completed. */
export const CALLBACK_BACKOFF_PERSISTENT_MAX_MS = 900_000;

/** A delivery logs `callback_retry` on its first retry of each reason and every Nth one of that reason. */
export const CALLBACK_RETRY_LOG_EVERY = 20;

/** Most callback sends in flight at once: two full admissions' worth. */
export const CALLBACK_MAX_IN_FLIGHT = 2 * ADMISSION_CAP;

/**
 * Builds the TLS 1.3-only agent the callback path uses (D2).
 *
 * @param extra - Test-only extra trust anchors for a loopback TLS server.
 */
export function createCallbackAgent(extra: { readonly ca?: string } = {}): https.Agent {
  return new https.Agent({
    minVersion: "TLSv1.3",
    keepAlive: false,
    ...(extra.ca !== undefined ? { ca: extra.ca } : {}),
  });
}

/**
 * Posts one callback (D2). Rejects on a request error and on a response error or abort; reads
 * at most {@link CALLBACK_ANSWER_CAP_BYTES} of the answer, then discards the rest.
 *
 * @param url - `WORKER_ORIGIN` + `/v1/callbacks/stage`.
 * @param headers - Signed headers.
 * @param body - The exact signed body bytes.
 * @param purgeSignal - Aborted by purge or shutdown; combined with a 30 s send timeout.
 * @param options.agent - The TLS 1.3 agent.
 * @param options.onSecureConnect - Called with the negotiated key-exchange group name.
 * @returns The answer's HTTP status.
 */
export function postCallback(
  url: string,
  headers: Readonly<Record<string, string>>,
  body: Uint8Array,
  purgeSignal: AbortSignal,
  options: { readonly agent: https.Agent; readonly onSecureConnect?: (group: string) => void },
): Promise<{ readonly status: number }> {
  return new Promise((resolve, reject) => {
    const target = new URL(url);
    const signal = AbortSignal.any([purgeSignal, AbortSignal.timeout(CALLBACK_SEND_TIMEOUT_MS)]);
    const req = https.request(
      {
        protocol: target.protocol,
        hostname: target.hostname,
        port: target.port === "" ? 443 : Number(target.port),
        path: target.pathname,
        method: "POST",
        agent: options.agent,
        signal,
        headers: { ...headers, "content-length": String(body.byteLength) },
      },
      (res) => {
        let read = 0;
        let settled = false;
        const finish = (): void => {
          if (settled) return;
          settled = true;
          resolve({ status: res.statusCode ?? 0 });
        };
        res.on("data", (chunk: Buffer) => {
          read += chunk.byteLength;
          if (read > CALLBACK_ANSWER_CAP_BYTES) {
            finish();
            res.destroy();
          }
        });
        res.on("end", finish);
        res.on("error", (err) => {
          if (!settled) {
            settled = true;
            reject(err);
          }
        });
        res.on("aborted", () => {
          if (!settled) {
            settled = true;
            reject(new Error("callback response aborted"));
          }
        });
      },
    );
    req.on("socket", (socket) => {
      socket.once("secureConnect", () => {
        const getInfo: unknown = Reflect.get(socket, "getEphemeralKeyInfo");
        const info: unknown = typeof getInfo === "function" ? Reflect.apply(getInfo, socket, []) : null;
        const name: unknown = info !== null && typeof info === "object" ? Reflect.get(info, "name") : undefined;
        options.onSecureConnect?.(typeof name === "string" && name.length > 0 ? name : "unknown");
      });
    });
    req.on("error", reject);
    req.end(body);
  });
}

/**
 * The production transport: {@link postCallback} on the TLS 1.3 agent, logging the negotiated
 * group once per process as `callback_tls_negotiated` (the PQC measurement for #14327).
 */
export function createHttpsTransport(options: { readonly log: LogFn; readonly agent?: https.Agent }): CallbackTransport {
  const agent = options.agent ?? createCallbackAgent();
  let tlsLogged = false;
  return (request) =>
    postCallback(request.url, request.headers, request.body, request.signal, {
      agent,
      onSecureConnect: (group) => {
        if (tlsLogged) return;
        tlsLogged = true;
        options.log({ event: "callback_tls_negotiated", reason: group.replace(/[^A-Za-z0-9_-]/g, "").slice(0, 64) || "unknown" });
      },
    });
}

/**
 * Builds a callback body from a completed row's columns (never from a stored blob).
 *
 * @param row - A completed row.
 * @returns The exact bytes to sign and send.
 * @throws {TypeError} When the row is not completed.
 */
export function buildCallbackBody(row: OpsRow): Uint8Array<ArrayBuffer> {
  if (row.state !== "completed" || row.outcome === null) throw new TypeError("callback body needs a completed row");
  const fields: Record<string, WireScalar> = {
    runId: row.runId,
    tenantIdHash: row.tenantIdHash,
    projectIdHash: row.projectIdHash,
    stage: row.stage,
    stageAttempt: row.stageAttempt,
    executionEpoch: row.executionEpoch,
    opKey: row.opKey,
    eventType: CALLBACK_EVENT_TYPE,
    outcome: row.outcome,
  };
  if (row.outcome === "succeeded" && row.headSha !== null) fields["headSha"] = row.headSha;
  if (row.outcome === "failed" && row.reason !== null) fields["reason"] = row.reason;
  return buildSignedBody(fields).bytes;
}

/** How one answer is handled (D5 table). */
export type AnswerAction = "delivered" | "abandon_terminal" | "abandon_rejected" | "retry";

/**
 * Classifies a Worker answer per the D5 callback table.
 *
 * @param status - The HTTP status, or `null` for a transport error.
 */
export function classifyAnswer(status: number | null): AnswerAction {
  if (status === 200 || status === 202) return "delivered";
  if (status === 409 || status === 404 || status === 410) return "abandon_terminal";
  if (status === 400 || status === 413) return "abandon_rejected";
  return "retry";
}

/**
 * The next un-jittered backoff base: double the previous one (the first is the D5 floor), capped
 * at 60 s until `CALLBACK_BACKOFF_ESCALATE_AFTER_MS` after the stage completed, and at
 * `CALLBACK_BACKOFF_PERSISTENT_MAX_MS` from then on.
 *
 * @param previousBaseMs - The previous base, or 0 before the first retry.
 * @param sinceCompletedMs - Time since the stage completed, not since the first failed send.
 */
export function nextBackoffBaseMs(previousBaseMs: number, sinceCompletedMs: number): number {
  const cap = sinceCompletedMs >= CALLBACK_BACKOFF_ESCALATE_AFTER_MS ? CALLBACK_BACKOFF_PERSISTENT_MAX_MS : CALLBACK_BACKOFF_MAX_MS;
  return Math.min(cap, Math.max(CALLBACK_BACKOFF_MIN_MS, previousBaseMs * 2));
}

/** Whether a delivery's `count`th retry for one reason writes a `callback_retry` line. */
export function shouldLogRetry(count: number): boolean {
  return count === 1 || count % CALLBACK_RETRY_LOG_EVERY === 0;
}

/** The `reason` of a `callback_retry` line: the status class. */
export function retryReason(status: number | null): string {
  if (status === null) return "transport_error";
  if (status === 401 || status === 503 || status === 429 || status === 403) return `http_${status}`;
  return `http_${Math.floor(status / 100)}xx`;
}

/** Dependencies of {@link CallbackDelivery}. */
export interface CallbackDeliveryDeps {
  readonly store: () => RunnerStore | null;
  readonly clock: Clock;
  readonly log: LogFn;
  readonly transport: CallbackTransport;
  readonly sleep: Sleep;
  readonly random: () => number;
  readonly newNonce: () => string;
  /**
   * `null` when the secrets file is absent: no callback is signed (never with an empty key); each
   * row stays `pending` for the next start with secrets, and one `invariant_violation
   * reason=callback_secret_missing` line is logged per process.
   */
  readonly callbackSecret: string | null;
  readonly workerOrigin: string;
  /**
   * D5 409/404/410: abort the attempt if still running and delete its workspace. The delivery
   * awaits the returned promise, so its settle covers the cleanup.
   */
  readonly onTerminalAnswer: (key: OpsKey) => Promise<void>;
}

interface DeliveryEntry {
  readonly key: OpsKey;
  readonly tenantIdHash: string;
  readonly controller: AbortController;
  again: boolean;
  done: Promise<void>;
}

/** The outcome of one send. */
interface SendAttempt {
  readonly row: OpsRow;
  readonly deadline: number;
  readonly status: number | null;
}

/** Counting semaphore with FIFO waiters. */
class SendSlots {
  private free: number;
  private readonly waiters: Array<() => void> = [];

  constructor(size: number) {
    this.free = size;
  }

  /**
   * Takes a slot, in this tick when one is free. `true` means the caller owns a slot; `false` means
   * `signal` aborted, before the call or while waiting, and the caller owns nothing.
   */
  acquire(signal: AbortSignal): boolean | Promise<boolean> {
    if (signal.aborted) return false;
    if (this.free > 0) {
      this.free -= 1;
      return true;
    }
    return new Promise((resolve) => {
      const grant = (): void => {
        signal.removeEventListener("abort", onAbort);
        resolve(true);
      };
      const onAbort = (): void => {
        this.waiters.splice(this.waiters.indexOf(grant), 1);
        resolve(false);
      };
      signal.addEventListener("abort", onAbort, { once: true });
      this.waiters.push(grant);
    });
  }

  /** Hands the slot to the longest waiter, or frees it. */
  release(): void {
    const next = this.waiters.shift();
    if (next === undefined) this.free += 1;
    else next();
  }
}

/** Owns every in-flight callback delivery of this process. */
export class CallbackDelivery {
  private readonly deps: CallbackDeliveryDeps;
  private readonly entries = new Map<string, DeliveryEntry>();
  private readonly slots = new SendSlots(CALLBACK_MAX_IN_FLIGHT);
  private secretMissingLogged = false;

  constructor(deps: CallbackDeliveryDeps) {
    this.deps = deps;
  }

  /** Number of in-flight deliveries. */
  get size(): number {
    return this.entries.size;
  }

  /** Settle promises of every in-flight delivery (tests). */
  pending(): Promise<void>[] {
    return [...this.entries.values()].map((e) => e.done);
  }

  /**
   * Registers and starts the delivery of `row`'s callback in this tick. A delivery already in
   * flight for the same key is asked to run once more instead of starting a second sender; one
   * already aborted (a dropped store whose settle is still pending) counts as absent, so a
   * re-enqueue after a remount starts a fresh delivery.
   */
  enqueue(row: OpsKey & { readonly tenantIdHash: string }): void {
    const id = opsKeyId(row);
    const existing = this.entries.get(id);
    if (existing !== undefined && !existing.controller.signal.aborted) {
      existing.again = true;
      return;
    }
    const controller = new AbortController();
    const entry: DeliveryEntry = {
      key: { opKey: row.opKey, executionEpoch: row.executionEpoch, stageAttempt: row.stageAttempt },
      tenantIdHash: row.tenantIdHash,
      controller,
      again: false,
      done: Promise.resolve(),
    };
    this.entries.set(id, entry);
    entry.done = (async () => {
      do {
        entry.again = false;
        await this.deliver(entry.key, controller.signal);
      } while (entry.again && !controller.signal.aborted);
    })()
      .catch((err: unknown) => {
        if (!isAbortError(err)) {
          this.deps.log({
            event: "invariant_violation",
            reason: `callback_${err instanceof Error ? err.name : "unknown"}`.slice(0, 64),
            opKey: entry.key.opKey,
          });
        }
      })
      .finally(() => {
        if (this.entries.get(id) === entry) this.entries.delete(id);
      });
  }

  /** Aborts every delivery of a tenant hash in this tick; returns their settle promises. */
  abortTenant(tenantIdHash: string): Promise<void>[] {
    const out: Promise<void>[] = [];
    for (const entry of this.entries.values()) {
      if (entry.tenantIdHash === tenantIdHash) {
        entry.controller.abort("purge");
        out.push(entry.done);
      }
    }
    return out;
  }

  /** Aborts every delivery and resolves once all have settled (rows stay `pending`). */
  async shutdown(): Promise<void> {
    const dones: Promise<void>[] = [];
    for (const entry of this.entries.values()) {
      entry.controller.abort("shutdown");
      dones.push(entry.done);
    }
    await Promise.allSettled(dones);
  }

  private jitter(base: number): number {
    const jittered = base / 2 + (base / 2) * this.deps.random();
    return Math.min(base, Math.max(CALLBACK_BACKOFF_MIN_MS, Math.round(jittered)));
  }

  private abandon(store: RunnerStore, row: OpsRow, reason: string): void {
    if (store.settleCallback(row, "abandoned")) {
      this.deps.log({ event: "callback_abandoned", reason, opKey: row.opKey, runId: row.runId, tenantIdHash: row.tenantIdHash });
    }
  }

  private async sendOnce(row: OpsRow, secret: string, signal: AbortSignal): Promise<number | null> {
    const body = buildCallbackBody(row);
    const timestampSec = String(Math.floor(this.deps.clock.now() / 1000));
    const nonce = this.deps.newNonce();
    const executionEpoch = String(row.executionEpoch);
    const signature = await createCanonicalHmacHeader({
      secret,
      direction: "runner-to-worker",
      method: "POST",
      path: CALLBACK_PATH,
      timestampSec,
      nonce,
      opKey: row.opKey,
      executionEpoch,
      bodyBytes: body,
    });
    if (signal.aborted) return null;
    try {
      const answer = await this.deps.transport({
        url: `${this.deps.workerOrigin}${CALLBACK_PATH}`,
        headers: {
          "content-type": "application/json",
          [WIRE_HEADERS.opKey]: row.opKey,
          [WIRE_HEADERS.timestamp]: timestampSec,
          [WIRE_HEADERS.nonce]: nonce,
          [WIRE_HEADERS.executionEpoch]: executionEpoch,
          [WIRE_HEADERS.signature]: signature,
        },
        body,
        signal,
      });
      return answer.status;
    } catch {
      return null;
    }
  }

  private async deliver(key: OpsKey, signal: AbortSignal): Promise<void> {
    const secret = this.deps.callbackSecret;
    if (secret === null) {
      if (!this.secretMissingLogged) {
        this.secretMissingLogged = true;
        this.deps.log({ event: "invariant_violation", reason: "callback_secret_missing", opKey: key.opKey });
      }
      return;
    }
    let base = 0;
    let sent = false;
    const retries = new Map<string, number>();
    for (;;) {
      const attempt = await this.attempt(key, secret, signal, sent);
      if (attempt === null) return;
      sent = true;
      const { row, deadline, status } = attempt;
      const current = this.deps.store();
      if (current === null) return;
      const action = classifyAnswer(status);
      switch (action) {
        case "delivered":
          current.settleCallback(row, "delivered");
          return;
        case "abandon_terminal": {
          const cleanup = this.deps.onTerminalAnswer(row);
          this.abandon(current, row, `http_${status ?? 0}`);
          await cleanup;
          return;
        }
        case "abandon_rejected":
          this.deps.log({ event: "callback_rejected", reason: `http_${status ?? 0}`, opKey: row.opKey, runId: row.runId });
          this.abandon(current, row, `http_${status ?? 0}`);
          return;
        case "retry": {
          const reason = retryReason(status);
          const count = (retries.get(reason) ?? 0) + 1;
          retries.set(reason, count);
          if (shouldLogRetry(count)) {
            this.deps.log({ event: "callback_retry", reason, opKey: row.opKey, runId: row.runId });
          }
          const now = this.deps.clock.now();
          // Measured from the stored completion time, so a restart or a re-send keeps the long cap.
          base = nextBackoffBaseMs(base, now - (row.completedMs ?? now));
          const wait = Math.min(this.jitter(base), deadline - now);
          if (wait > 0) {
            try {
              await this.deps.sleep(wait, signal);
            } catch (err) {
              if (isAbortError(err) || signal.aborted) return;
              throw err;
            }
          }
          break;
        }
        default: {
          const never: never = action;
          throw new TypeError(`unhandled answer action ${String(never)}`);
        }
      }
    }
  }

  /**
   * One send under a send slot, which is given back before the answer is acted on, so neither a
   * backoff wait nor a terminal cleanup holds one. The row is read again after the wait for the
   * slot, synchronously, and a slot that is free is taken in the same tick.
   *
   * @param sent - Whether this delivery, not an earlier one, sent before (names the reason of a passed deadline).
   * @returns `null` when the delivery is over: aborted, store dropped, row settled or deadline passed.
   */
  private async attempt(key: OpsKey, secret: string, signal: AbortSignal, sent: boolean): Promise<SendAttempt | null> {
    const slot = this.slots.acquire(signal);
    if (slot !== true && !(await slot)) return null;
    try {
      if (signal.aborted) return null;
      const store = this.deps.store();
      if (store === null) return null;
      const row = store.getOps(key);
      if (row === undefined || row.state !== "completed" || row.callbackState !== "pending") return null;
      const deadline = row.deadlineMs + CALLBACK_DEADLINE_GRACE_MS;
      if (this.deps.clock.now() >= deadline) {
        this.abandon(store, row, sent ? "deadline_passed" : "deadline_passed_unsent");
        return null;
      }
      const status = await this.sendOnce(row, secret, signal);
      return signal.aborted ? null : { row, deadline, status };
    } finally {
      this.slots.release();
    }
  }
}
