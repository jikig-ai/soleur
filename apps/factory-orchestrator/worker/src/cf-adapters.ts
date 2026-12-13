/**
 * Gate 2 Cloudflare `workerd` runtime adapters & durable cross-isolate inbox.
 *
 * Pure TypeScript (zero `cloudflare:workers` import) so every adapter and the
 * durable DO-backed nonce/callback-dedup store is 100% unit-testable offline
 * under `bun test --preload ./test/no-network.ts`.
 */

import {
  GuardRefusalError,
  UTF8_DECODER,
  assertSegmentId,
  isRecord,
  readCapped,
  type TelemetrySink,
} from "./contracts.ts";
import type { MainGuardStorage, MainGuardStorageTxn } from "./main-guard-do.ts";
import type { NonceReplayStore, WorkflowStepPort } from "./workflow.ts";

/**
 * Durable cross-isolate callback deduplication and nonce replay inbox port.
 *
 * Replaces Gate 1's isolate-local `DEFAULT_ISOLATE_STATE` Maps/Sets so two
 * Worker isolates handling concurrent or retried callbacks share one atomic,
 * EU-pinned durable deduplication store.
 */
export interface DurableCallbackInboxPort {
  /**
   * Atomically checks & records a nonce across isolates.
   * Returns `false` if the nonce was already seen and unexpired; `true` if fresh.
   */
  checkAndRecordNonce(
    scope: "callback" | "main_guard_edge",
    nonce: string,
    nowMs: number,
    ttlMs: number,
  ): Promise<boolean>;

  /**
   * Atomically claims an in-flight callback dedup key before invoking
   * `orchestrator.deliverEvent`. Returns `"duplicate"` if already processed or
   * currently in-flight; `"claimed"` if this caller owns delivery.
   */
  claimCallback(dedupKey: string, nowMs: number, leaseMs: number): Promise<"claimed" | "duplicate">;

  /** Marks a claimed callback dedup key as durably processed for `ttlMs`. */
  completeCallback(dedupKey: string, nowMs: number, ttlMs: number): Promise<void>;

  /** Releases an in-flight claim when delivery fails before completion so retries proceed. */
  releaseCallbackClaim(dedupKey: string): Promise<void>;
}

interface InboxPersistedRecord {
  readonly nonces: Record<string, number>;
  readonly processed: Record<string, number>;
  readonly inFlight: Record<string, number>;
}

const INBOX_STORAGE_KEY = "durable_callback_inbox_v1";
const INBOX_MAX_ENTRIES = 10_000;
const INBOX_MAX_BODY_BYTES = 16 * 1024;

function pruneExpired(
  map: Record<string, number>,
  nowMs: number,
  maxEntries: number,
): Record<string, number> {
  const entries = Object.entries(map).filter(([, expiresAt]) => expiresAt > nowMs);
  if (entries.length > maxEntries) {
    entries.sort((a, b) => a[1] - b[1]);
    entries.splice(0, entries.length - maxEntries);
  }
  const out: Record<string, number> = Object.create(null) as Record<string, number>;
  for (const [k, v] of entries) {
    out[k] = v;
  }
  return out;
}

function emptyInboxRecord(): InboxPersistedRecord {
  return {
    nonces: Object.create(null) as Record<string, number>,
    processed: Object.create(null) as Record<string, number>,
    inFlight: Object.create(null) as Record<string, number>,
  };
}

/**
 * Durable-Object-storage-backed cross-isolate nonce & callback dedup inbox.
 *
 * Uses lazy on-write TTL pruning (zero alarms, hibernation-safe) and serializes
 * mutations inside `storage.transaction(...)`.
 */
export class DoStorageCallbackInbox implements DurableCallbackInboxPort {
  private readonly storage: MainGuardStorage;
  private readonly maxEntries: number;

  constructor(storage: MainGuardStorage, maxEntries = INBOX_MAX_ENTRIES) {
    this.storage = storage;
    this.maxEntries = maxEntries;
  }

  private async load(txn: MainGuardStorageTxn): Promise<InboxPersistedRecord> {
    const raw = await txn.get<InboxPersistedRecord>(INBOX_STORAGE_KEY);
    if (raw === undefined) {
      return emptyInboxRecord();
    }
    return {
      nonces: Object.assign(Object.create(null) as Record<string, number>, raw.nonces),
      processed: Object.assign(Object.create(null) as Record<string, number>, raw.processed),
      inFlight: Object.assign(Object.create(null) as Record<string, number>, raw.inFlight),
    };
  }

  async checkAndRecordNonce(
    scope: "callback" | "main_guard_edge",
    nonce: string,
    nowMs: number,
    ttlMs: number,
  ): Promise<boolean> {
    const scopedKey = `${scope}:${nonce}`;
    return this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const nonces = pruneExpired(state.nonces, nowMs, this.maxEntries);
      if (nonces[scopedKey] !== undefined) {
        await txn.put(INBOX_STORAGE_KEY, { ...state, nonces });
        return false;
      }
      nonces[scopedKey] = nowMs + ttlMs;
      await txn.put(INBOX_STORAGE_KEY, { ...state, nonces });
      return true;
    });
  }

  async claimCallback(
    dedupKey: string,
    nowMs: number,
    leaseMs: number,
  ): Promise<"claimed" | "duplicate"> {
    return this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const processed = pruneExpired(state.processed, nowMs, this.maxEntries);
      const inFlight = pruneExpired(state.inFlight, nowMs, this.maxEntries);
      if (processed[dedupKey] !== undefined || inFlight[dedupKey] !== undefined) {
        await txn.put(INBOX_STORAGE_KEY, { ...state, processed, inFlight });
        return "duplicate";
      }
      inFlight[dedupKey] = nowMs + leaseMs;
      await txn.put(INBOX_STORAGE_KEY, { ...state, processed, inFlight });
      return "claimed";
    });
  }

  async completeCallback(dedupKey: string, nowMs: number, ttlMs: number): Promise<void> {
    await this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const processed = pruneExpired(state.processed, nowMs, this.maxEntries);
      const inFlight = pruneExpired(state.inFlight, nowMs, this.maxEntries);
      delete inFlight[dedupKey];
      processed[dedupKey] = nowMs + ttlMs;
      await txn.put(INBOX_STORAGE_KEY, { ...state, processed, inFlight });
    });
  }

  async releaseCallbackClaim(dedupKey: string): Promise<void> {
    await this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const inFlight = Object.assign(
        Object.create(null) as Record<string, number>,
        state.inFlight,
      );
      delete inFlight[dedupKey];
      await txn.put(INBOX_STORAGE_KEY, { ...state, inFlight });
    });
  }
}

/**
 * Adapts a `DurableCallbackInboxPort` to the `NonceReplayStore` interface used
 * by `verifyCanonicalHmacHeader()`.
 */
export function createDurableNonceStoreAdapter(
  inbox: DurableCallbackInboxPort,
  scope: "callback" | "main_guard_edge",
): NonceReplayStore {
  return {
    checkAndRecord(nonce: string, nowMs: number, ttlMs: number): Promise<boolean> {
      return inbox.checkAndRecordNonce(scope, nonce, nowMs, ttlMs);
    },
  };
}

/**
 * HTTP-RPC Durable Object handler wrapping `DoStorageCallbackInbox` so
 * `CallbackInboxDOEntrypoint` serves cross-isolate calls over internal DO RPC.
 */
export class CallbackInboxDO {
  private readonly inbox: DoStorageCallbackInbox;
  private readonly internalSecret: string;

  constructor(deps: { readonly storage: MainGuardStorage; readonly internalSecret: string }) {
    this.inbox = new DoStorageCallbackInbox(deps.storage);
    this.internalSecret = deps.internalSecret;
  }

  async fetch(request: Request): Promise<Response> {
    if (request.method !== "POST") {
      return new Response(JSON.stringify({ reason: "method_not_allowed" }), {
        status: 405,
        headers: { "content-type": "application/json" },
      });
    }
    const token = request.headers.get("x-soleur-inbox-secret") ?? "";
    if (this.internalSecret.length === 0 || token !== this.internalSecret) {
      return new Response(JSON.stringify({ reason: "invalid_signature" }), {
        status: 401,
        headers: { "content-type": "application/json" },
      });
    }

    const bodyRead = await readCapped(request, INBOX_MAX_BODY_BYTES);
    if (!bodyRead.ok) {
      return new Response(JSON.stringify({ reason: bodyRead.reason }), {
        status: 413,
        headers: { "content-type": "application/json" },
      });
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(UTF8_DECODER.decode(bodyRead.bytes));
    } catch {
      return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
        status: 400,
        headers: { "content-type": "application/json" },
      });
    }
    if (!isRecord(parsed) || typeof parsed["op"] !== "string") {
      return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
        status: 400,
        headers: { "content-type": "application/json" },
      });
    }

    const op = parsed["op"];
    if (op === "check_nonce") {
      const scope = parsed["scope"];
      const nonce = parsed["nonce"];
      const nowMs = parsed["nowMs"];
      const ttlMs = parsed["ttlMs"];
      if (
        (scope !== "callback" && scope !== "main_guard_edge") ||
        typeof nonce !== "string" ||
        typeof nowMs !== "number" ||
        typeof ttlMs !== "number"
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      const fresh = await this.inbox.checkAndRecordNonce(scope, nonce, nowMs, ttlMs);
      return new Response(JSON.stringify({ fresh }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (op === "claim_callback") {
      const dedupKey = parsed["dedupKey"];
      const nowMs = parsed["nowMs"];
      const leaseMs = parsed["leaseMs"];
      if (
        typeof dedupKey !== "string" ||
        typeof nowMs !== "number" ||
        typeof leaseMs !== "number"
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      const result = await this.inbox.claimCallback(dedupKey, nowMs, leaseMs);
      return new Response(JSON.stringify({ result }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (op === "complete_callback") {
      const dedupKey = parsed["dedupKey"];
      const nowMs = parsed["nowMs"];
      const ttlMs = parsed["ttlMs"];
      if (
        typeof dedupKey !== "string" ||
        typeof nowMs !== "number" ||
        typeof ttlMs !== "number"
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      await this.inbox.completeCallback(dedupKey, nowMs, ttlMs);
      return new Response(JSON.stringify({ ok: true }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (op === "release_callback") {
      const dedupKey = parsed["dedupKey"];
      if (typeof dedupKey !== "string") {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      await this.inbox.releaseCallbackClaim(dedupKey);
      return new Response(JSON.stringify({ ok: true }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
      status: 400,
      headers: { "content-type": "application/json" },
    });
  }
}

export interface CallbackInboxDONamespace {
  jurisdiction(location: string): {
    idFromName(name: string): unknown;
    get(id: unknown): { fetch(input: Request | string, init?: RequestInit): Promise<Response> };
  };
}

/**
 * Worker-side client calling the EU-pinned `CallbackInboxDO` namespace.
 * Always pins `.jurisdiction("eu")` on every lookup.
 */
export class CloudflareDurableCallbackInboxClient implements DurableCallbackInboxPort {
  private readonly namespace: CallbackInboxDONamespace;
  private readonly shardKey: string;
  private readonly internalSecret: string;
  private readonly telemetry: TelemetrySink | undefined;

  constructor(deps: {
    readonly namespace: CallbackInboxDONamespace;
    readonly shardKey: string;
    readonly internalSecret: string;
    readonly telemetry?: TelemetrySink;
  }) {
    this.namespace = deps.namespace;
    this.shardKey = assertSegmentId(deps.shardKey, "shardKey");
    this.internalSecret = deps.internalSecret;
    this.telemetry = deps.telemetry;
  }

  private async rpc<T>(payload: Record<string, unknown>): Promise<T> {
    const euNs = this.namespace.jurisdiction("eu");
    const stub = euNs.get(euNs.idFromName(this.shardKey));
    const response = await stub.fetch(
      new Request("https://do.internal/v1/inbox", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-inbox-secret": this.internalSecret,
        },
        body: JSON.stringify(payload),
      }),
    );
    if (!response.ok) {
      this.telemetry?.emit({
        event: "durable_inbox_rpc_error",
        level: "error",
        reason: `http_${response.status}`,
        surface: "worker_callback",
      });
      throw new GuardRefusalError(
        "invalid_signature",
        response.status,
        `Durable callback inbox RPC failed with HTTP ${response.status}`,
      );
    }
    return (await response.json()) as T;
  }

  async checkAndRecordNonce(
    scope: "callback" | "main_guard_edge",
    nonce: string,
    nowMs: number,
    ttlMs: number,
  ): Promise<boolean> {
    const res = await this.rpc<{ readonly fresh: boolean }>({
      op: "check_nonce",
      scope,
      nonce,
      nowMs,
      ttlMs,
    });
    return res.fresh === true;
  }

  async claimCallback(
    dedupKey: string,
    nowMs: number,
    leaseMs: number,
  ): Promise<"claimed" | "duplicate"> {
    const res = await this.rpc<{ readonly result: "claimed" | "duplicate" }>({
      op: "claim_callback",
      dedupKey,
      nowMs,
      leaseMs,
    });
    return res.result === "claimed" ? "claimed" : "duplicate";
  }

  async completeCallback(dedupKey: string, nowMs: number, ttlMs: number): Promise<void> {
    await this.rpc<{ readonly ok: boolean }>({
      op: "complete_callback",
      dedupKey,
      nowMs,
      ttlMs,
    });
  }

  async releaseCallbackClaim(dedupKey: string): Promise<void> {
    await this.rpc<{ readonly ok: boolean }>({
      op: "release_callback",
      dedupKey,
    });
  }
}

/**
 * Minimal structural type of Cloudflare Durable Object `ctx.storage`.
 */
export interface CfDurableObjectStorageLike {
  get<T>(key: string): Promise<T | undefined>;
  put<T>(key: string, value: T): Promise<void>;
  delete(key: string): Promise<boolean>;
  transaction<T>(closure: (txn: MainGuardStorageTxn) => Promise<T>): Promise<T>;
}

/**
 * Wraps Cloudflare `ctx.storage` directly into `MainGuardStorage` with zero
 * alarm registrations (`alarmCalls === 0`).
 */
export function adaptCfDurableObjectStorage(
  cfStorage: CfDurableObjectStorageLike,
): MainGuardStorage {
  return {
    get: <T>(key: string) => cfStorage.get<T>(key),
    put: <T>(key: string, value: T) => cfStorage.put<T>(key, value),
    delete: (key: string) => cfStorage.delete(key),
    transaction: <T>(closure: (txn: MainGuardStorageTxn) => Promise<T>) =>
      cfStorage.transaction(closure),
  };
}

/**
 * Adapts a Cloudflare Workflows `WorkflowStep` to our pure `WorkflowStepPort`.
 */
export function adaptCfWorkflowStep(cfStep: {
  do<T>(name: string, callback: () => Promise<T>): Promise<T>;
  waitForEvent<T>(
    name: string,
    options: { readonly type: string; readonly timeout?: string | number },
  ): Promise<{ readonly payload: T; readonly timestamp: Date; readonly type: string }>;
}): WorkflowStepPort {
  return {
    do<T>(name: string, fn: () => Promise<T>): Promise<T> {
      return cfStep.do(name, fn);
    },
    waitForEvent<T>(
      name: string,
      options: { readonly type: string; readonly timeout: string | number },
    ): Promise<{ readonly payload: T; readonly timestamp: Date; readonly type: string }> {
      return cfStep.waitForEvent<T>(name, {
        type: options.type,
        timeout: options.timeout,
      });
    },
  };
}
