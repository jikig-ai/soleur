import "./no-network.ts";

import { createHash } from "node:crypto";

import type {
  HealthSignal,
  RunState,
  RunStateRepository,
  TelemetryEvent,
  TelemetrySink,
} from "../src/contracts.ts";
import type {
  QueueBatchPort,
  QueueBindingPort,
  QueueMessagePort,
  R2BucketPort,
  R2ListResultPort,
  R2ObjectPort,
} from "../src/compounding-pipeline.ts";
import type {
  MainGuardDOId,
  MainGuardDONamespace,
  MainGuardDOStub,
  MainGuardStorage,
  MainGuardStorageTxn,
} from "../src/main-guard-do.ts";
import type {
  TunnelFetcher,
  WorkflowBindingPort,
  WorkflowInstancePort,
  WorkflowStepPort,
} from "../src/workflow.ts";
import { signCanonicalHmacResponse } from "../../contract/canonical-hmac.ts";
import { SIGNED_STATUSES, type RunnerRoute } from "../../contract/runner-wire.ts";

/** The request fields a signed runner response is bound to. */
export interface SignableRequest {
  readonly url: string;
  readonly headers: Readonly<Record<string, string>>;
}

/** Lower-cased header map of a `Request` (or a recorded request). */
export function requestHeaderMap(req: Request): Record<string, string> {
  const headers: Record<string, string> = {};
  req.headers.forEach((v, k) => {
    headers[k.toLowerCase()] = v;
  });
  return headers;
}

/** The runner route a URL path names (`/v1/dispatch`, `/v1/reconcile`, `/v1/purge`); dispatch otherwise. */
export function routeOfUrl(url: string): RunnerRoute {
  const path = new URL(url).pathname;
  if (path === "/v1/reconcile") return "reconcile";
  if (path === "/v1/purge") return "purge";
  return "dispatch";
}

/**
 * Builds a runner response signed with direction `runner-to-worker-response` against the
 * request (ADR-352 T5). `fields` are merged after `{ status, opKey }` (the opKey read from the
 * request's `soleur-op-key` header unless `fields.opKey` overrides it); `rawBody` signs those
 * exact bytes instead. `timestampSec` defaults to the request's own timestamp.
 */
export async function signedRunnerResponse(input: {
  readonly request: SignableRequest;
  readonly secret: string;
  readonly status: number;
  readonly fields?: Readonly<Record<string, unknown>>;
  readonly rawBody?: string;
  readonly headers?: Readonly<Record<string, string>>;
  readonly timestampSec?: string;
}): Promise<Response> {
  const h = input.request.headers;
  const opKey = h["soleur-op-key"] ?? "";
  const bodyText =
    input.rawBody ?? JSON.stringify({ status: input.status, opKey, ...(input.fields ?? {}) });
  const bodyBytes = new TextEncoder().encode(bodyText);
  const timestampSec = input.timestampSec ?? h["x-soleur-timestamp"] ?? "0";
  const signature = await signCanonicalHmacResponse({
    secret: input.secret,
    request: {
      method: "POST",
      path: new URL(input.request.url).pathname,
      nonce: h["x-soleur-nonce"] ?? "",
      opKey,
      executionEpoch: h["x-soleur-execution-epoch"] ?? "",
    },
    timestampSec,
    bodyBytes,
  });
  return new Response(bodyText, {
    status: input.status,
    headers: {
      "content-type": "application/json",
      "x-soleur-timestamp": timestampSec,
      "x-soleur-signature": signature,
      ...(input.headers ?? {}),
    },
  });
}

/**
 * A tunnel fetcher answering every request with a runner response signed against it
 * (default: a signed 202). `onFetch` runs first, for counting or side effects.
 */
export function signedRunnerFetcher(
  secret: string,
  answer: { readonly status?: number; readonly fields?: Readonly<Record<string, unknown>> } = {},
  onFetch?: () => void,
): TunnelFetcher {
  return {
    async fetch(input: Request | string, init?: RequestInit): Promise<Response> {
      onFetch?.();
      const req = typeof input === "string" ? new Request(input, init) : input;
      return signedRunnerResponse({
        request: { url: req.url, headers: requestHeaderMap(req) },
        secret,
        status: answer.status ?? 202,
        ...(answer.fields !== undefined ? { fields: answer.fields } : {}),
      });
    },
  };
}

/** Injectable deterministic clock (zero real sleeps in tests). */
export class FakeClock {
  private currentMs: number;

  constructor(initialIso = "2026-12-12T12:00:00.000Z") {
    this.currentMs = Date.parse(initialIso);
  }

  nowMs(): number {
    return this.currentMs;
  }

  nowIso(): string {
    return new Date(this.currentMs).toISOString();
  }

  advanceMs(deltaMs: number): void {
    this.currentMs += deltaMs;
  }
}

/** Deterministic seeded PRNG for property tests (<=500 iterations). */
export function mulberry32(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/**
 * Dynamically constructs synthetic secret/PII shapes at runtime so committed
 * test files carry zero literal token prefixes (cq-test-fixtures-synthesized-only).
 */
export function synthSecret(
  kind:
    | "anthropic"
    | "openai"
    | "github_ghs"
    | "aws_akia"
    | "aws_asia"
    | "stripe"
    | "doppler"
    | "supabase"
    | "pem"
    | "age"
    | "jwt"
    | "bearer"
    | "cred_url"
    | "email"
    | "ipv6"
    | "ipv4",
): string {
  switch (kind) {
    case "anthropic":
      return ["sk", "ant", "api03", "SyntheticTestToken9876543210"].join("-");
    case "openai":
      return ["sk", "proj", "SyntheticOpenAiToken1234567890"].join("-");
    case "github_ghs":
      return ["ghs", "SyntheticAppToken1234567890abcdef"].join("_");
    case "aws_akia":
      return ["AK", "IA", "IOSFODNN7EXAMPLE"].join("");
    case "aws_asia":
      return ["AS", "IA", "IOSFODNN7EXAMPLE"].join("");
    case "stripe":
      return ["sk", "live", "SyntheticStripeSecret123456"].join("_");
    case "doppler":
      return ["dp", "st", "prd", "SyntheticDopplerToken1234567890"].join(".");
    case "supabase":
      return ["sbp", "0123456789abcdef0123456789abcdef"].join("_");
    case "pem":
      return [
        "-----BEG",
        "IN RSA PRI",
        "VATE KEY-----\nMIIE_SYNTHETIC_BODY\n-----END RSA PRI",
        "VATE KEY-----",
      ].join("");
    case "age":
      return ["AGE", "SECRET", "KEY", "1SYNTHETICTESTKEY0123456789ABCDEF"].join("-");
    case "jwt":
      return [
        "eyJhbGciOiJIUzI1NiJ9",
        "eyJzdWIiOiJ0ZXN0LXVzZXIifQ",
        "synthetic_signature_123456",
      ].join(".");
    case "bearer":
      return ["Authorization: Bea", "rer SyntheticBearerToken1234567890"].join("");
    case "cred_url":
      return ["https://svc", "SyntheticPass123", "internal.example.com/hook"].join(":").replace(":internal", "@internal");
    case "email":
      return ["founder.test", "example.com"].join("@");
    case "ipv6":
      return "2001:0db8:85a3:0000:0000:8a2e:0370:7334";
    case "ipv4":
      return "203.0.113.42";
  }
}

export class InMemoryTelemetrySink implements TelemetrySink {
  readonly events: TelemetryEvent[] = [];

  emit(event: TelemetryEvent): void {
    this.events.push(event);
  }
}

export class InMemoryRunStateRepository implements RunStateRepository {
  private readonly runs = new Map<string, RunState>();

  async getRun(runId: string): Promise<RunState | null> {
    return this.runs.get(runId) ?? null;
  }

  async createRun(state: RunState): Promise<void> {
    if (this.runs.has(state.runId)) {
      throw new Error(`Run already exists: ${state.runId}`);
    }
    this.runs.set(state.runId, state);
  }

  async transitionRun(
    runId: string,
    expectedVersion: number,
    patch: Partial<Omit<RunState, "runId" | "tenantId" | "projectId" | "repoId" | "version">>,
  ): Promise<{ readonly ok: true; readonly state: RunState } | { readonly ok: false; readonly reason: string }> {
    const current = this.runs.get(runId);
    if (current === undefined) {
      return { ok: false, reason: "run_not_found" };
    }
    if (current.version !== expectedVersion) {
      return { ok: false, reason: "version_conflict" };
    }
    const next: RunState = {
      ...current,
      ...patch,
      version: current.version + 1,
    };
    this.runs.set(runId, next);
    return { ok: true, state: next };
  }
}

/**
 * In-memory Durable Object transactional storage mirroring apps/keyward/worker MemStorage.
 * Supports concurrency barriers (`holdTransactions`), injected rollback (`failTx`),
 * write/read counters, and alarm spying (`alarmCalls === 0` hibernation check).
 */
export type DOStorageLike = MainGuardStorage & {
  setAlarm?(scheduledTime: number | Date): Promise<void>;
};

export type DOStorageTxnLike = MainGuardStorageTxn;

type TxOutcome<T> = { readonly ok: true; readonly value: T } | { readonly ok: false; readonly err: unknown };

export class MemStorage implements DOStorageLike {
  private data = new Map<string, unknown>();
  private queue: Promise<void> = Promise.resolve();
  private holdRemaining = 0;
  private holdWaiters: Array<() => void> = [];
  failNextTx = false;
  writeCount = 0;
  readCount = 0;
  alarmCalls = 0;

  /**
   * Holds `count` concurrent `transaction()` entries at a barrier before releasing
   * them sequentially, proving atomic serialization under concurrent callers.
   */
  holdTransactions(count: number): void {
    this.holdRemaining = count;
    this.holdWaiters = [];
  }

  async get<T>(key: string): Promise<T | undefined> {
    this.readCount += 1;
    const val = this.data.get(key);
    // Safety: in-memory test double mirrors DurableObjectStorage.get<T> generic contract.
    return val === undefined ? undefined : (structuredClone(val) as T);
  }

  async put<T>(key: string, value: T): Promise<void> {
    this.writeCount += 1;
    this.data.set(key, structuredClone(value));
  }

  async delete(key: string): Promise<boolean> {
    this.writeCount += 1;
    return this.data.delete(key);
  }

  async setAlarm(_scheduledTime: number | Date): Promise<void> {
    this.alarmCalls += 1;
  }

  async transaction<T>(closure: (txn: DOStorageTxnLike) => Promise<T>): Promise<T> {
    if (this.holdRemaining > 0) {
      this.holdRemaining -= 1;
      if (this.holdRemaining > 0) {
        await new Promise<void>((resolve) => {
          this.holdWaiters.push(resolve);
        });
      } else {
        for (const release of this.holdWaiters) {
          release();
        }
        this.holdWaiters = [];
      }
    }

    const run = this.queue.then(async (): Promise<TxOutcome<T>> => {
      const snapshot = new Map<string, unknown>();
      for (const [k, v] of this.data.entries()) {
        snapshot.set(k, structuredClone(v));
      }
      let localReads = 0;
      let localWrites = 0;
      const txn: DOStorageTxnLike = {
        get: async <V>(key: string): Promise<V | undefined> => {
          localReads += 1;
          const v = snapshot.get(key);
          // Safety: in-memory test double mirrors DurableObjectStorage.get<V> generic contract.
          return v === undefined ? undefined : (structuredClone(v) as V);
        },
        put: async <V>(key: string, value: V): Promise<void> => {
          localWrites += 1;
          snapshot.set(key, structuredClone(value));
        },
        delete: async (key: string): Promise<boolean> => {
          localWrites += 1;
          return snapshot.delete(key);
        },
      };

      try {
        const value = await closure(txn);
        if (this.failNextTx) {
          this.failNextTx = false;
          throw new Error("MemStorage: injected transaction commit failure");
        }
        this.data = snapshot;
        this.readCount += localReads;
        this.writeCount += localWrites;
        return { ok: true, value };
      } catch (err) {
        this.readCount += localReads;
        return { ok: false, err };
      }
    });

    this.queue = run.then(
      () => undefined,
      () => undefined,
    );
    const outcome = await run;

    if (!outcome.ok) {
      throw outcome.err;
    }
    return outcome.value;
  }
}

/** Cloudflare Workflows event-type regex (verified against official docs). */
export const CF_WORKFLOW_EVENT_TYPE_RE = /^[a-zA-Z0-9_][a-zA-Z0-9-_]*$/;
export const CF_WORKFLOW_EVENT_TYPE_MAX_LEN = 100;

export type WorkflowStepLike = WorkflowStepPort;
export type WorkflowInstanceLike = WorkflowInstancePort;
export type WorkflowBindingLike = WorkflowBindingPort;

interface PendingWaiter {
  readonly eventType: string;
  readonly resolve: (value: { readonly payload: unknown; readonly timestamp: Date; readonly type: string }) => void;
  readonly reject: (err: unknown) => void;
}

/**
 * Deterministic in-memory Cloudflare Workflows runtime implementing:
 * - strict CF event-type regex & 100-char ceiling
 * - FIFO early-callback buffering before `step.waitForEvent`
 * - per-instance step-name memoization
 * - timeout exception throwing (`WaitForEventTimeoutError`) & non-timeout fault injection
 * - `jurisdiction: "eu"` call spy & `terminate()` cancellation
 */
export class FakeWorkflowRuntime implements WorkflowBindingLike {
  readonly jurisdictionCalls: Array<string | undefined> = [];
  readonly executedSteps: Array<{ readonly instanceId: string; readonly stepName: string }> = [];
  /** Every non-memoized `step.sleep`, in order (also appended to `executedSteps`). */
  readonly sleptSteps: Array<{ readonly instanceId: string; readonly stepName: string; readonly durationMs: number }> = [];
  readonly memoizedSteps = new Map<string, Map<string, unknown>>();
  readonly bufferedEvents = new Map<string, Map<string, Array<{ readonly payload: unknown; readonly timestamp: Date }>>>();
  readonly waiters = new Map<string, PendingWaiter[]>();
  readonly cancelledIds = new Set<string>();
  readonly createdParams = new Map<string, unknown>();
  private readonly instances = new Map<string, WorkflowInstanceLike>();
  private readonly clock: FakeClock;
  nextWaitError: Error | null = null;
  autoTimeoutOnUnbufferedWait = false;

  constructor(clock: FakeClock) {
    this.clock = clock;
  }

  private assertValidEventType(type: string): void {
    if (type.length === 0 || type.length > CF_WORKFLOW_EVENT_TYPE_MAX_LEN || !CF_WORKFLOW_EVENT_TYPE_RE.test(type)) {
      throw new Error(`Cloudflare Workflows: invalid event type "${type}"`);
    }
  }

  async create(options: {
    readonly id: string;
    readonly params: unknown;
    readonly jurisdiction?: string;
  }): Promise<WorkflowInstanceLike> {
    this.jurisdictionCalls.push(options.jurisdiction);
    if (options.jurisdiction !== "eu") {
      throw new Error(`FakeWorkflowRuntime: expected jurisdiction="eu", got ${String(options.jurisdiction)}`);
    }
    this.createdParams.set(options.id, structuredClone(options.params));
    if (!this.memoizedSteps.has(options.id)) {
      this.memoizedSteps.set(options.id, new Map());
    }
    if (!this.bufferedEvents.has(options.id)) {
      this.bufferedEvents.set(options.id, new Map());
    }
    if (!this.waiters.has(options.id)) {
      this.waiters.set(options.id, []);
    }
    const instance: WorkflowInstanceLike = {
      id: options.id,
      sendEvent: async (event) => {
        this.assertValidEventType(event.type);
        const ts = new Date(this.clock.nowMs());
        const list = this.waiters.get(options.id) ?? [];
        const matchIdx = list.findIndex((w) => w.eventType === event.type);
        if (matchIdx !== -1) {
          const [waiter] = list.splice(matchIdx, 1);
          if (waiter !== undefined) {
            waiter.resolve({ payload: structuredClone(event.payload), timestamp: ts, type: event.type });
          }
          return;
        }
        const byType = this.bufferedEvents.get(options.id) ?? new Map();
        const q = byType.get(event.type) ?? [];
        q.push({ payload: structuredClone(event.payload), timestamp: ts });
        byType.set(event.type, q);
        this.bufferedEvents.set(options.id, byType);
      },
      terminate: async () => {
        this.cancelledIds.add(options.id);
        const list = this.waiters.get(options.id) ?? [];
        while (list.length > 0) {
          const w = list.shift();
          w?.reject(new Error("Workflow instance terminated"));
        }
      },
    };
    this.instances.set(options.id, instance);
    return instance;
  }

  async get(id: string): Promise<WorkflowInstanceLike> {
    const inst = this.instances.get(id);
    if (inst === undefined) {
      throw new Error(`Workflow instance not found: ${id}`);
    }
    return inst;
  }

  createStepForInstance(instanceId: string): WorkflowStepLike {
    const memo = this.memoizedSteps.get(instanceId) ?? new Map<string, unknown>();
    this.memoizedSteps.set(instanceId, memo);

    return {
      do: async <T>(name: string, fn: () => Promise<T>): Promise<T> => {
        if (memo.has(name)) {
          return structuredClone(memo.get(name)) as T;
        }
        this.executedSteps.push({ instanceId, stepName: name });
        const result = await fn();
        memo.set(name, structuredClone(result));
        return result;
      },
      waitForEvent: async <T>(
        name: string,
        options: { readonly type: string; readonly timeout: string | number },
      ): Promise<{ readonly payload: T; readonly timestamp: Date; readonly type: string }> => {
        this.assertValidEventType(options.type);
        if (memo.has(name)) {
          return structuredClone(memo.get(name)) as {
            readonly payload: T;
            readonly timestamp: Date;
            readonly type: string;
          };
        }
        this.executedSteps.push({ instanceId, stepName: name });

        if (this.nextWaitError !== null) {
          const err = this.nextWaitError;
          this.nextWaitError = null;
          throw err;
        }

        const byType = this.bufferedEvents.get(instanceId);
        const q = byType?.get(options.type);
        if (q !== undefined && q.length > 0) {
          const item = q.shift();
          if (item !== undefined) {
            const eventObj = {
              payload: item.payload as T,
              timestamp: item.timestamp,
              type: options.type,
            };
            memo.set(name, structuredClone(eventObj));
            return eventObj;
          }
        }

        if (this.autoTimeoutOnUnbufferedWait) {
          const timeoutErr = new Error(
            `Execution timed out waiting for event "${options.type}" after ${String(options.timeout)}`,
          );
          timeoutErr.name = "WaitForEventTimeoutError";
          throw timeoutErr;
        }

        const resolved = await new Promise<{
          readonly payload: unknown;
          readonly timestamp: Date;
          readonly type: string;
        }>((resolve, reject) => {
          const list = this.waiters.get(instanceId) ?? [];
          list.push({ eventType: options.type, resolve, reject });
          this.waiters.set(instanceId, list);
        });
        memo.set(name, structuredClone(resolved));
        return resolved as { readonly payload: T; readonly timestamp: Date; readonly type: string };
      },
      // Memoized like `step.do`; a fresh sleep advances the fake clock by its duration.
      sleep: async (name: string, durationMs: number): Promise<void> => {
        if (memo.has(name)) {
          return;
        }
        this.executedSteps.push({ instanceId, stepName: name });
        this.sleptSteps.push({ instanceId, stepName: name, durationMs });
        this.clock.advanceMs(durationMs);
        memo.set(name, null);
      },
    };
  }

  triggerTimeout(instanceId: string, eventType: string): void {
    const list = this.waiters.get(instanceId) ?? [];
    const idx = list.findIndex((w) => w.eventType === eventType);
    if (idx === -1) {
      throw new Error(`No active waiter for (${instanceId}, ${eventType})`);
    }
    const [waiter] = list.splice(idx, 1);
    const err = new Error(`Execution timed out waiting for event "${eventType}"`);
    err.name = "WaitForEventTimeoutError";
    waiter?.reject(err);
  }
}

export type DOIdLike = MainGuardDOId;
export type DOStubLike = MainGuardDOStub;
export type DONamespaceLike = MainGuardDONamespace;

/**
 * In-memory Durable Object namespace enforcing `.jurisdiction("eu")` pinning.
 * Records every bare `idFromName()` call and refuses non-EU stubs.
 */
export class FakeMainGuardNamespace implements DONamespaceLike {
  readonly bareIdFromNameCalls: string[] = [];
  readonly jurisdictionCalls: string[] = [];
  readonly storages = new Map<string, MemStorage>();
  private readonly factory: (storage: MemStorage) => { fetch(req: Request): Promise<Response> };
  private readonly objects = new Map<string, { fetch(req: Request): Promise<Response> }>();

  constructor(factory: (storage: MemStorage) => { fetch(req: Request): Promise<Response> }) {
    this.factory = factory;
  }

  idFromName(name: string): DOIdLike {
    this.bareIdFromNameCalls.push(name);
    return { name, jurisdiction: null };
  }

  jurisdiction(location: string): {
    idFromName(name: string): DOIdLike;
    get(id: DOIdLike): DOStubLike;
  } {
    this.jurisdictionCalls.push(location);
    return {
      idFromName: (name: string): DOIdLike => ({ name, jurisdiction: location }),
      get: (id: DOIdLike): DOStubLike => this.get(id),
    };
  }

  get(id: DOIdLike): DOStubLike {
    if (id.jurisdiction !== "eu") {
      throw new Error(
        `FakeMainGuardNamespace: refusing Durable Object access with jurisdiction=${String(id.jurisdiction)} (expected "eu")`,
      );
    }
    let obj = this.objects.get(id.name);
    if (obj === undefined) {
      const storage = new MemStorage();
      this.storages.set(id.name, storage);
      obj = this.factory(storage);
      this.objects.set(id.name, obj);
    }
    const target = obj;
    return {
      fetch: (input: Request | string, init?: RequestInit): Promise<Response> => {
        const req = typeof input === "string" ? new Request(input, init) : input;
        return target.fetch(req);
      },
    };
  }
}

export type QueueMessageLike<T = unknown> = QueueMessagePort<T>;
export type QueueBatchLike<T = unknown> = QueueBatchPort<T>;
export type QueueBindingLike<T = unknown> = QueueBindingPort<T>;

/**
 * In-memory Cloudflare Queue (EU) with 128 KB hard ceiling, per-message ack/retry,
 * and dead-letter queue routing after `maxRetries`.
 */
export class FakeQueue<T = unknown> implements QueueBindingLike<T> {
  readonly name: string;
  readonly jurisdiction: string;
  readonly maxRetries: number;
  readonly pending: Array<{ readonly id: string; readonly body: T; attempts: number; readonly timestamp: Date }> = [];
  readonly acked: Array<{ readonly id: string; readonly body: T }> = [];
  readonly deadLetterQueue: Array<{ readonly id: string; readonly body: T; readonly attempts: number }> = [];
  readonly sentSizes: number[] = [];
  private nextId = 1;
  private readonly clock: FakeClock;

  constructor(name: string, clock: FakeClock, opts: { readonly jurisdiction?: string; readonly maxRetries?: number } = {}) {
    this.name = name;
    this.clock = clock;
    this.jurisdiction = opts.jurisdiction ?? "eu";
    this.maxRetries = opts.maxRetries ?? 3;
  }

  async send(body: T): Promise<void> {
    if (this.jurisdiction !== "eu") {
      throw new Error(`FakeQueue: non-EU queue jurisdiction refused (${this.jurisdiction})`);
    }
    const bytes = new TextEncoder().encode(JSON.stringify(body)).byteLength;
    if (bytes > 128_000) {
      throw new Error(`Cloudflare Queues: message size ${bytes} exceeds 128000 byte limit`);
    }
    this.sentSizes.push(bytes);
    this.pending.push({
      id: `msg-${this.nextId++}`,
      body: structuredClone(body),
      attempts: 1,
      timestamp: new Date(this.clock.nowMs()),
    });
  }

  async deliverBatch(consumer: (batch: QueueBatchLike<T>) => Promise<void>): Promise<void> {
    const batchItems = this.pending.splice(0, this.pending.length);
    const requeue: typeof batchItems = [];
    const messages: QueueMessageLike<T>[] = batchItems.map((item) => {
      let settled = false;
      return {
        id: item.id,
        body: item.body,
        attempts: item.attempts,
        timestamp: item.timestamp,
        ack: () => {
          if (settled) return;
          settled = true;
          this.acked.push({ id: item.id, body: item.body });
        },
        retry: () => {
          if (settled) return;
          settled = true;
          if (item.attempts >= this.maxRetries) {
            this.deadLetterQueue.push({ id: item.id, body: item.body, attempts: item.attempts });
          } else {
            requeue.push({ ...item, attempts: item.attempts + 1 });
          }
        },
      };
    });

    await consumer({ queue: this.name, messages });

    // Any unsettled message defaults to retry per Cloudflare Queue semantics.
    for (const msg of messages) {
      const wasAcked = this.acked.some((a) => a.id === msg.id);
      const wasDlq = this.deadLetterQueue.some((d) => d.id === msg.id);
      const wasRequeued = requeue.some((r) => r.id === msg.id);
      if (!wasAcked && !wasDlq && !wasRequeued) {
        msg.retry();
      }
    }
    this.pending.push(...requeue);
  }
}

export type R2ObjectLike = R2ObjectPort;
export type R2ListResultLike = R2ListResultPort;
export type R2BucketLike = R2BucketPort;

export interface R2LifecycleRule {
  readonly prefix: string;
  readonly maxAgeDays: number;
}

/**
 * In-memory Cloudflare R2 bucket (EU) with configurable pagination (`pageSize`),
 * put-count spying, and deterministic leading-prefix lifecycle TTL evaluation.
 */
export class FakeR2Bucket implements R2BucketLike {
  readonly jurisdiction: string;
  readonly pageSize: number;
  readonly lifecycleRules: ReadonlyArray<R2LifecycleRule>;
  putCount = 0;
  deleteCount = 0;
  private readonly objects = new Map<string, { readonly body: string; readonly size: number; readonly uploadedMs: number }>();
  private readonly clock: FakeClock;

  constructor(
    clock: FakeClock,
    opts: {
      readonly jurisdiction?: string;
      readonly pageSize?: number;
      readonly lifecycleRules?: ReadonlyArray<R2LifecycleRule>;
    } = {},
  ) {
    this.clock = clock;
    this.jurisdiction = opts.jurisdiction ?? "eu";
    this.pageSize = opts.pageSize ?? 1000;
    this.lifecycleRules = opts.lifecycleRules ?? [
      { prefix: "v1/erased-tenants/", maxAgeDays: 30 },
      { prefix: "v1/forensic-transcripts/", maxAgeDays: 30 },
      { prefix: "v1/stage-manifests/", maxAgeDays: 90 },
      { prefix: "v1/structured-evidence/", maxAgeDays: 90 },
    ];
  }

  async put(key: string, value: string): Promise<{ readonly key: string; readonly size: number }> {
    if (this.jurisdiction !== "eu") {
      throw new Error(`FakeR2Bucket: non-EU jurisdiction refused (${this.jurisdiction})`);
    }
    const size = new TextEncoder().encode(value).byteLength;
    this.putCount += 1;
    this.objects.set(key, { body: value, size, uploadedMs: this.clock.nowMs() });
    return { key, size };
  }

  /** Conditional put: `etag` must equal the stored one; `null` writes only when the key is absent. */
  async putIfUnchanged(key: string, value: string, etag: string | null): Promise<boolean> {
    const stored = this.objects.get(key);
    if ((stored === undefined ? null : FakeR2Bucket.etagOf(stored.body)) !== etag) return false;
    await this.put(key, value);
    return true;
  }

  /** Content-derived, like R2's etag: the same bytes give the same value. */
  private static etagOf(body: string): string {
    return createHash("sha256").update(body, "utf8").digest("hex");
  }

  async get(key: string): Promise<R2ObjectLike | null> {
    const entry = this.objects.get(key);
    if (entry === undefined) return null;
    return {
      key,
      size: entry.size,
      uploaded: new Date(entry.uploadedMs),
      etag: FakeR2Bucket.etagOf(entry.body),
      text: async () => entry.body,
    };
  }

  async delete(keys: string | ReadonlyArray<string>): Promise<void> {
    const list = typeof keys === "string" ? [keys] : keys;
    for (const k of list) {
      if (this.objects.delete(k)) {
        this.deleteCount += 1;
      }
    }
  }

  async list(options: { readonly prefix?: string; readonly cursor?: string; readonly limit?: number } = {}): Promise<R2ListResultLike> {
    const prefix = options.prefix ?? "";
    const cursor = options.cursor;
    const matching = [...this.objects.entries()]
      .filter(([key]) => key.startsWith(prefix) && (cursor === undefined || key > cursor))
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));

    const effectiveLimit = Math.min(options.limit ?? this.pageSize, this.pageSize);
    const slice = matching.slice(0, effectiveLimit);
    const truncated = matching.length > slice.length;
    const lastKey = slice.at(-1)?.[0];

    return {
      objects: slice.map(([key, entry]) => ({
        key,
        size: entry.size,
        uploaded: new Date(entry.uploadedMs),
      })),
      truncated,
      ...(truncated && lastKey !== undefined ? { cursor: lastKey } : {}),
    };
  }

  /** Evaluates leading-prefix lifecycle TTL rules at the current FakeClock time. */
  applyLifecycleRules(): string[] {
    const nowMs = this.clock.nowMs();
    const expired: string[] = [];
    for (const [key, entry] of this.objects.entries()) {
      for (const rule of this.lifecycleRules) {
        if (key.startsWith(rule.prefix)) {
          const ageMs = nowMs - entry.uploadedMs;
          if (ageMs >= rule.maxAgeDays * 24 * 60 * 60 * 1000) {
            this.objects.delete(key);
            expired.push(key);
          }
          break;
        }
      }
    }
    return expired;
  }

  keys(): string[] {
    return [...this.objects.keys()].sort();
  }
}

export type FetcherLike = TunnelFetcher;

export interface FakeTunnelRecordedRequest {
  readonly url: string;
  readonly method: string;
  readonly headers: Record<string, string>;
  readonly bodyText: string;
  readonly redirect: RequestRedirect | undefined;
}

/**
 * In-process Hetzner Tunnel origin Fetcher fake supporting HTTP 202 acceptance,
 * non-202 status injection (200/401/403/409/429/502/503/504/524), redirect refusal,
 * and early-callback race hooks.
 */
export class FakeTunnelOrigin implements FetcherLike {
  readonly recorded: FakeTunnelRecordedRequest[] = [];
  nextStatus = 202;
  nextBody: Record<string, unknown> = { accepted: true };
  nextHeaders: Record<string, string> = {};
  simulateRedirect = false;
  simulateAbortTimeout = false;
  onBeforeRespond?: (req: FakeTunnelRecordedRequest) => Promise<void>;
  /**
   * When set, a status the wire table marks signed for the request's route is answered with
   * `{ status, opKey, ...nextBody }` signed with this secret (ADR-352 T5), as the runner does.
   */
  responseSecret: string | null;
  /** Forces an unsigned answer even for a signed status (signature-missing tests). */
  unsigned = false;

  constructor(responseSecret: string | null = null) {
    this.responseSecret = responseSecret;
  }

  async fetch(input: Request | string, init?: RequestInit): Promise<Response> {
    const req = typeof input === "string" ? new Request(input, init) : input;
    const bodyText = await req.text();
    const headers: Record<string, string> = {};
    req.headers.forEach((v, k) => {
      headers[k.toLowerCase()] = v;
    });
    const entry: FakeTunnelRecordedRequest = {
      url: req.url,
      method: req.method,
      headers,
      bodyText,
      redirect: init?.redirect ?? req.redirect,
    };
    this.recorded.push(entry);

    if (this.simulateAbortTimeout) {
      const err = new Error("The operation was aborted due to timeout");
      err.name = "TimeoutError";
      throw err;
    }

    if (this.simulateRedirect) {
      if (entry.redirect === "error") {
        throw new TypeError("Failed to fetch: unexpected redirect");
      }
      return new Response("", { status: 302, headers: { location: "https://evil.example/redirect" } });
    }

    if (this.onBeforeRespond !== undefined) {
      await this.onBeforeRespond(entry);
    }

    if (
      this.responseSecret !== null &&
      !this.unsigned &&
      SIGNED_STATUSES[routeOfUrl(entry.url)].includes(this.nextStatus)
    ) {
      const { status: _s, opKey: _o, ...rest } = this.nextBody;
      return signedRunnerResponse({
        request: entry,
        secret: this.responseSecret,
        status: this.nextStatus,
        fields: rest,
        headers: this.nextHeaders,
      });
    }

    return new Response(JSON.stringify(this.nextBody), {
      status: this.nextStatus,
      headers: {
        "content-type": "application/json",
        ...this.nextHeaders,
      },
    });
  }
}

export interface FakeCheckRunRecord {
  readonly headSha: string;
  readonly name: string;
  readonly status: "queued" | "in_progress" | "completed";
  readonly conclusion?: "success" | "failure" | "cancelled";
  readonly externalId: string;
  readonly summary: string;
}

export interface FakeQueuedPr {
  readonly prNumber: number;
  readonly headSha: string;
  readonly mergeGroupSha: string;
  readonly baseSha: string;
  readonly lane: "normal" | "repair";
  readonly runId: string;
  state: "QUEUED" | "AWAITING_CHECKS" | "LOCKED" | "MERGED" | "EJECTED_CONFLICT" | "EJECTED_OPEN";
  siblingChecks: Record<string, "queued" | "in_progress" | "success" | "failure">;
}

/**
 * Deterministic GitHub Merge Queue + Branch Ruleset API fake.
 * Enforces GitHub's real direct-merge refusal when a `merge_queue` ruleset is active.
 */
export class FakeGitHubMergeQueue {
  mergeQueueActive = true;
  maxEntriesToBuild = 1;
  maxEntriesToMerge = 3;
  rulesetPreflightError = false;
  transientDequeueError = false;
  dequeueErrorStatus: number | null = null;
  readonly entries = new Map<number, FakeQueuedPr>();
  readonly checkRuns: FakeCheckRunRecord[] = [];
  readonly enqueueCalls: Array<{ readonly prNumber: number; readonly jump: boolean }> = [];
  readonly dequeueCalls: number[] = [];
  readonly directMergeCalls: Array<{ readonly prNumber: number; readonly expectedHeadOid: string }> = [];

  async getBranchRules(
    _repoId: string,
    _branch: string,
  ): Promise<{
    readonly mergeQueueActive: boolean;
    readonly maxEntriesToBuild: number;
    readonly maxEntriesToMerge: number;
  }> {
    if (this.rulesetPreflightError) {
      throw new Error("GitHub API 500: branch ruleset endpoint unavailable");
    }
    return {
      mergeQueueActive: this.mergeQueueActive,
      maxEntriesToBuild: this.maxEntriesToBuild,
      maxEntriesToMerge: this.maxEntriesToMerge,
    };
  }

  async createOrUpdateCheckRun(record: FakeCheckRunRecord): Promise<void> {
    this.checkRuns.push(record);
  }

  async getMergeGroupChecks(
    prNumber: number,
  ): Promise<Readonly<Record<string, "queued" | "in_progress" | "success" | "failure">>> {
    const entry = this.entries.get(prNumber);
    if (entry === undefined) {
      return {};
    }
    return { ...entry.siblingChecks };
  }

  async enqueuePullRequest(pr: Omit<FakeQueuedPr, "state" | "siblingChecks">, opts: { readonly jump?: boolean; readonly siblingChecks?: Record<string, "queued" | "in_progress" | "success" | "failure"> } = {}): Promise<void> {
    this.enqueueCalls.push({ prNumber: pr.prNumber, jump: opts.jump === true });
    this.entries.set(pr.prNumber, {
      ...pr,
      state: "AWAITING_CHECKS",
      siblingChecks: opts.siblingChecks ?? {},
    });
  }

  async listQueuedPullRequests(): Promise<ReadonlyArray<FakeQueuedPr>> {
    return [...this.entries.values()].filter(
      (e) => e.state === "QUEUED" || e.state === "AWAITING_CHECKS" || e.state === "LOCKED",
    );
  }

  async dequeuePullRequest(prNumber: number): Promise<{ readonly ok: true } | { readonly ok: false; readonly status: number; readonly message: string }> {
    this.dequeueCalls.push(prNumber);
    if (this.dequeueErrorStatus !== null) {
      return {
        ok: false,
        status: this.dequeueErrorStatus,
        message: `GitHub API HTTP ${this.dequeueErrorStatus}`,
      };
    }
    if (this.transientDequeueError) {
      return { ok: false, status: 503, message: "GitHub GraphQL transient 503" };
    }
    const entry = this.entries.get(prNumber);
    if (entry === undefined) {
      return { ok: false, status: 422, message: "Pull request is not currently in a merge queue" };
    }
    if (entry.state === "LOCKED") {
      // Simulate the real GitHub LOCKED-window race: merge finalized before dequeue landed.
      entry.state = "MERGED";
      return { ok: false, status: 422, message: "Pull request is not currently in a merge queue" };
    }
    if (entry.state === "MERGED" || entry.state === "EJECTED_CONFLICT" || entry.state === "EJECTED_OPEN") {
      return { ok: false, status: 422, message: "Pull request is not currently in a merge queue" };
    }
    entry.state = "EJECTED_OPEN";
    return { ok: true };
  }

  async getPullRequestState(prNumber: number): Promise<{
    readonly state: "OPEN" | "MERGED" | "CLOSED";
    readonly mergeable: "MERGEABLE" | "CONFLICTING" | "UNKNOWN";
  }> {
    const entry = this.entries.get(prNumber);
    if (entry === undefined) {
      return { state: "OPEN", mergeable: "MERGEABLE" };
    }
    if (entry.state === "MERGED") {
      return { state: "MERGED", mergeable: "UNKNOWN" };
    }
    if (entry.state === "EJECTED_CONFLICT") {
      return { state: "OPEN", mergeable: "CONFLICTING" };
    }
    return { state: "OPEN", mergeable: "MERGEABLE" };
  }

  async mergePullRequest(input: {
    readonly prNumber: number;
    readonly expectedHeadOid: string;
  }): Promise<{ readonly merged: boolean; readonly mergeSha?: string; readonly error?: string }> {
    this.directMergeCalls.push(input);
    if (this.mergeQueueActive) {
      return {
        merged: false,
        error: "Changes must be made through the merge queue.",
      };
    }
    return { merged: true, mergeSha: `merged${input.expectedHeadOid.slice(0, 8)}` };
  }
}

export function makeHealthySignal(
  source: HealthSignal["source"],
  clock: FakeClock,
  overrides: Partial<HealthSignal> = {},
): HealthSignal {
  return {
    source,
    verdict: "healthy",
    observedAtIso: clock.nowIso(),
    ttlSeconds: 300,
    commitSha: "abcdef1234567890",
    ...(source === "deploy" ? { deployedSha: "abcdef1234567890" } : {}),
    ...overrides,
  };
}
