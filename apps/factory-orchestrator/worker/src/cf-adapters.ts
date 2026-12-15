/**
 * Gate 2 Cloudflare `workerd` runtime adapters & durable cross-isolate inbox.
 *
 * Pure TypeScript (zero `cloudflare:workers` import) so every adapter and the
 * durable DO-backed nonce/callback-dedup store is 100% unit-testable offline
 * under `bun test --preload ./test/no-network.ts`.
 */

import {
  CONTROL_OR_SEP_RE,
  FORBIDDEN_PROTO_KEYS,
  GuardRefusalError,
  UTF8_DECODER,
  UTF8_ENCODER,
  assertSegmentId,
  bytesToHex,
  hexToBytes,
  isRecord,
  readCapped,
  type TelemetrySink,
} from "./contracts.ts";
import type { QueueBindingPort, R2BucketPort, R2ListResultPort, R2ObjectPort } from "./compounding-pipeline.ts";
import type { MainGuardStorage, MainGuardStorageTxn } from "./main-guard-do.ts";
import type { NonceReplayStore, WorkflowStepPort } from "./workflow.ts";

export const CALLBACK_INBOX_HMAC_DOMAIN = "soleur-factory/v1/callback-inbox";

export type DurableNonceScope = "callback" | "main_guard_edge" | "privacy";

export const ALLOWED_NONCE_SCOPES: ReadonlySet<DurableNonceScope> = new Set<DurableNonceScope>([
  "callback",
  "main_guard_edge",
  "privacy",
]);

export function isDurableNonceScope(value: unknown): value is DurableNonceScope {
  return typeof value === "string" && ALLOWED_NONCE_SCOPES.has(value as DurableNonceScope);
}

/**
 * Durable cross-isolate callback deduplication and nonce replay inbox port.
 *
 * Replaces Gate 1's isolate-local `DEFAULT_ISOLATE_STATE` Maps/Sets so two
 * Worker isolates handling concurrent or retried callbacks share one atomic,
 * EU-pinned durable deduplication store.
 */
export interface DurableCallbackInboxPort {
  checkAndRecordNonce(
    scope: DurableNonceScope,
    nonce: string,
    nowMs: number,
    ttlMs: number,
  ): Promise<boolean>;
  claimCallback(dedupKey: string, nowMs: number, leaseMs: number): Promise<"claimed" | "duplicate">;
  completeCallback(dedupKey: string, nowMs: number, ttlMs: number): Promise<void>;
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
const MAX_KEY_LEN = 256;
const MAX_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_LEASE_MS = 10 * 60 * 1000;

const INBOX_KEY_CACHE = new Map<string, Promise<CryptoKey>>();

function importInboxHmacKey(secret: string): Promise<CryptoKey> {
  const cached = INBOX_KEY_CACHE.get(secret);
  if (cached !== undefined) return cached;
  if (INBOX_KEY_CACHE.size >= 16) INBOX_KEY_CACHE.clear();
  const encoded = UTF8_ENCODER.encode(secret);
  const raw = new Uint8Array(new ArrayBuffer(encoded.byteLength));
  raw.set(encoded);
  const promise = crypto.subtle.importKey(
    "raw",
    raw,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign", "verify"],
  );
  INBOX_KEY_CACHE.set(secret, promise);
  return promise;
}

function buildDomainSeparatedInboxBytes(bodyBytes: Uint8Array): Uint8Array<ArrayBuffer> {
  const prefix = UTF8_ENCODER.encode(`${CALLBACK_INBOX_HMAC_DOMAIN}\n`);
  const out = new Uint8Array(new ArrayBuffer(prefix.byteLength + bodyBytes.byteLength));
  out.set(prefix, 0);
  out.set(bodyBytes, prefix.byteLength);
  return out;
}

async function signInboxBodyHex(secret: string, bodyBytes: Uint8Array): Promise<string> {
  const key = await importInboxHmacKey(secret);
  const sig = await crypto.subtle.sign("HMAC", key, buildDomainSeparatedInboxBytes(bodyBytes));
  return bytesToHex(new Uint8Array(sig));
}

async function verifyInboxBodyHex(
  secret: string,
  bodyBytes: Uint8Array,
  signatureHex: string,
): Promise<boolean> {
  if (secret.length === 0) return false;
  const sigBytes = hexToBytes(signatureHex);
  if (sigBytes === null || sigBytes.byteLength !== 32) return false;
  const key = await importInboxHmacKey(secret);
  return crypto.subtle.verify("HMAC", key, sigBytes, buildDomainSeparatedInboxBytes(bodyBytes));
}

function isValidInboxKey(key: unknown): key is string {
  return (
    typeof key === "string" &&
    key.length > 0 &&
    key.length <= MAX_KEY_LEN &&
    !CONTROL_OR_SEP_RE.test(key) &&
    !FORBIDDEN_PROTO_KEYS.has(key)
  );
}

function isPositiveFiniteInt(v: unknown, max: number): v is number {
  return typeof v === "number" && Number.isFinite(v) && v > 0 && v <= max;
}

function hasForbiddenKeys(obj: Record<string, unknown>, allowed: ReadonlySet<string>): boolean {
  for (const k of Object.keys(obj)) {
    if (FORBIDDEN_PROTO_KEYS.has(k) || !allowed.has(k)) {
      return true;
    }
  }
  return false;
}

function pruneExpired(
  map: Record<string, number>,
  nowMs: number,
  maxEntries: number,
): { readonly next: Record<string, number>; readonly changed: boolean } {
  const rawEntries = Object.entries(map);
  const entries = rawEntries.filter(([, expiresAt]) => expiresAt > nowMs);
  let changed = entries.length !== rawEntries.length;
  if (entries.length > maxEntries) {
    entries.sort((a, b) => a[1] - b[1]);
    entries.splice(0, entries.length - maxEntries);
    changed = true;
  }
  const out: Record<string, number> = Object.create(null) as Record<string, number>;
  for (const [k, v] of entries) {
    out[k] = v;
  }
  return { next: out, changed };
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
 * Uses lazy on-write TTL pruning (zero alarms, hibernation-safe), skips writes
 * on unchanged duplicate/replay rejections, and serializes mutations inside
 * `storage.transaction(...)`.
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
    scope: DurableNonceScope,
    nonce: string,
    nowMs: number,
    ttlMs: number,
  ): Promise<boolean> {
    if (
      !isDurableNonceScope(scope) ||
      !isValidInboxKey(nonce) ||
      !Number.isFinite(nowMs) ||
      !isPositiveFiniteInt(ttlMs, MAX_TTL_MS)
    ) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid inbox nonce parameters");
    }
    const scopedKey = `${scope}:${nonce}`;
    return this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const { next: nonces, changed } = pruneExpired(state.nonces, nowMs, this.maxEntries);
      if (nonces[scopedKey] !== undefined) {
        if (changed) {
          await txn.put(INBOX_STORAGE_KEY, { ...state, nonces });
        }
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
    if (!isValidInboxKey(dedupKey) || !Number.isFinite(nowMs) || !isPositiveFiniteInt(leaseMs, MAX_LEASE_MS)) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid inbox claim parameters");
    }
    return this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const pRes = pruneExpired(state.processed, nowMs, this.maxEntries);
      const fRes = pruneExpired(state.inFlight, nowMs, this.maxEntries);
      if (pRes.next[dedupKey] !== undefined || fRes.next[dedupKey] !== undefined) {
        if (pRes.changed || fRes.changed) {
          await txn.put(INBOX_STORAGE_KEY, { ...state, processed: pRes.next, inFlight: fRes.next });
        }
        return "duplicate";
      }
      fRes.next[dedupKey] = nowMs + leaseMs;
      await txn.put(INBOX_STORAGE_KEY, { ...state, processed: pRes.next, inFlight: fRes.next });
      return "claimed";
    });
  }

  async completeCallback(dedupKey: string, nowMs: number, ttlMs: number): Promise<void> {
    if (!isValidInboxKey(dedupKey) || !Number.isFinite(nowMs) || !isPositiveFiniteInt(ttlMs, MAX_TTL_MS)) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid inbox complete parameters");
    }
    await this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      const pRes = pruneExpired(state.processed, nowMs, this.maxEntries);
      const fRes = pruneExpired(state.inFlight, nowMs, this.maxEntries);
      delete fRes.next[dedupKey];
      pRes.next[dedupKey] = nowMs + ttlMs;
      await txn.put(INBOX_STORAGE_KEY, { ...state, processed: pRes.next, inFlight: fRes.next });
    });
  }

  async releaseCallbackClaim(dedupKey: string): Promise<void> {
    if (!isValidInboxKey(dedupKey)) {
      return;
    }
    await this.storage.transaction(async (txn) => {
      const state = await this.load(txn);
      if (state.inFlight[dedupKey] === undefined) {
        return;
      }
      const inFlight = Object.assign(
        Object.create(null) as Record<string, number>,
        state.inFlight,
      );
      delete inFlight[dedupKey];
      await txn.put(INBOX_STORAGE_KEY, { ...state, inFlight });
    });
  }
}

export function createDurableNonceStoreAdapter(
  inbox: DurableCallbackInboxPort,
  scope: DurableNonceScope,
): NonceReplayStore {
  return {
    checkAndRecord(nonce: string, nowMs: number, ttlMs: number): Promise<boolean> {
      return inbox.checkAndRecordNonce(scope, nonce, nowMs, ttlMs);
    },
  };
}

const CHECK_NONCE_KEYS = new Set(["op", "scope", "nonce", "nowMs", "ttlMs"]);
const CLAIM_CALLBACK_KEYS = new Set(["op", "dedupKey", "nowMs", "leaseMs"]);
const COMPLETE_CALLBACK_KEYS = new Set(["op", "dedupKey", "nowMs", "ttlMs"]);
const RELEASE_CALLBACK_KEYS = new Set(["op", "dedupKey"]);

/**
 * HTTP-RPC Durable Object handler wrapping `DoStorageCallbackInbox` with
 * constant-time domain-separated HMAC-SHA256 authentication.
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

    const bodyRead = await readCapped(request, INBOX_MAX_BODY_BYTES);
    if (!bodyRead.ok) {
      return new Response(JSON.stringify({ reason: bodyRead.reason }), {
        status: 413,
        headers: { "content-type": "application/json" },
      });
    }

    const sigHex = request.headers.get("x-soleur-inbox-signature") ?? "";
    const sigValid = await verifyInboxBodyHex(this.internalSecret, bodyRead.bytes, sigHex);
    if (!sigValid) {
      return new Response(JSON.stringify({ reason: "invalid_signature" }), {
        status: 401,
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
      if (
        hasForbiddenKeys(parsed, CHECK_NONCE_KEYS) ||
        !isDurableNonceScope(parsed["scope"]) ||
        !isValidInboxKey(parsed["nonce"]) ||
        typeof parsed["nowMs"] !== "number" ||
        !Number.isFinite(parsed["nowMs"]) ||
        !isPositiveFiniteInt(parsed["ttlMs"], MAX_TTL_MS)
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      const fresh = await this.inbox.checkAndRecordNonce(
        parsed["scope"],
        parsed["nonce"],
        parsed["nowMs"],
        parsed["ttlMs"],
      );
      return new Response(JSON.stringify({ fresh }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (op === "claim_callback") {
      if (
        hasForbiddenKeys(parsed, CLAIM_CALLBACK_KEYS) ||
        !isValidInboxKey(parsed["dedupKey"]) ||
        typeof parsed["nowMs"] !== "number" ||
        !Number.isFinite(parsed["nowMs"]) ||
        !isPositiveFiniteInt(parsed["leaseMs"], MAX_LEASE_MS)
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      const result = await this.inbox.claimCallback(
        parsed["dedupKey"],
        parsed["nowMs"],
        parsed["leaseMs"],
      );
      return new Response(JSON.stringify({ result }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (op === "complete_callback") {
      if (
        hasForbiddenKeys(parsed, COMPLETE_CALLBACK_KEYS) ||
        !isValidInboxKey(parsed["dedupKey"]) ||
        typeof parsed["nowMs"] !== "number" ||
        !Number.isFinite(parsed["nowMs"]) ||
        !isPositiveFiniteInt(parsed["ttlMs"], MAX_TTL_MS)
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      await this.inbox.completeCallback(parsed["dedupKey"], parsed["nowMs"], parsed["ttlMs"]);
      return new Response(JSON.stringify({ ok: true }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }

    if (op === "release_callback") {
      if (
        hasForbiddenKeys(parsed, RELEASE_CALLBACK_KEYS) ||
        !isValidInboxKey(parsed["dedupKey"])
      ) {
        return new Response(JSON.stringify({ reason: "invalid_envelope_value" }), {
          status: 400,
          headers: { "content-type": "application/json" },
        });
      }
      await this.inbox.releaseCallbackClaim(parsed["dedupKey"]);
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
 * Worker-side client calling the EU-pinned `CallbackInboxDO` namespace with
 * domain-separated HMAC-SHA256 request signing.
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
    const bodyText = JSON.stringify(payload);
    const bodyBytes = UTF8_ENCODER.encode(bodyText);
    const sigHex = await signInboxBodyHex(this.internalSecret, bodyBytes);
    const response = await stub.fetch(
      new Request("https://do.internal/v1/inbox", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-inbox-signature": sigHex,
        },
        body: bodyText,
      }),
    );
    if (!response.ok) {
      this.telemetry?.emit({
        event: "durable_inbox_rpc_error",
        level: "error",
        reason: `http_${response.status}`,
        surface: "worker_callback",
      });
      if (response.status === 401 || response.status === 403) {
        throw new GuardRefusalError(
          "invalid_signature",
          response.status,
          `Durable callback inbox RPC auth refused with HTTP ${response.status}`,
        );
      }
      throw new Error(`Durable callback inbox RPC failed with HTTP ${response.status}`);
    }
    return (await response.json()) as T;
  }

  async checkAndRecordNonce(
    scope: DurableNonceScope,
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

export interface CfDurableObjectStorageLike {
  get<T>(key: string): Promise<T | undefined>;
  put<T>(key: string, value: T): Promise<void>;
  delete(key: string): Promise<boolean>;
  transaction<T>(closure: (txn: MainGuardStorageTxn) => Promise<T>): Promise<T>;
}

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

/**
 * Native Cloudflare Workers `R2Bucket` bindings do not expose `.jurisdiction`
 * at runtime (jurisdiction is enforced at the IaC binding layer in `worker.tf`
 * and verified by `infra/main.test.sh` M13). This adapter wraps a native binding
 * with the IaC-pinned `"eu"` jurisdiction marker for `CloudflareR2ArtifactStore`.
 */
export interface CfNativeR2BucketLike {
  put(
    key: string,
    value: string | ArrayBuffer | ArrayBufferView,
    options?: { readonly customMetadata?: Record<string, string> },
  ): Promise<unknown>;
  get(key: string): Promise<R2ObjectPort | null>;
  delete(keys: string | string[]): Promise<void>;
  list(options?: {
    readonly prefix?: string;
    readonly cursor?: string;
    readonly limit?: number;
  }): Promise<R2ListResultPort>;
}

export function adaptCfR2Bucket(bucket: CfNativeR2BucketLike, jurisdiction: "eu"): R2BucketPort {
  return {
    jurisdiction,
    put: async (key: string, value: string): Promise<{ readonly key: string; readonly size: number }> => {
      await bucket.put(key, value);
      return { key, size: UTF8_ENCODER.encode(value).byteLength };
    },
    get: (key: string) => bucket.get(key),
    delete: (keys: string | ReadonlyArray<string>) =>
      bucket.delete(typeof keys === "string" ? keys : [...keys]),
    list: (options) => bucket.list(options),
  };
}

/**
 * Native Cloudflare Workers `Queue` bindings do not expose `.jurisdiction` at
 * runtime (jurisdiction is enforced on `cloudflare_queue` in `storage.tf` and
 * verified by `infra/main.test.sh`).
 */
export interface CfNativeQueueLike<T = unknown> {
  send(body: T): Promise<void>;
}

export function adaptCfQueueBinding<T>(
  queue: CfNativeQueueLike<T>,
  jurisdiction: "eu",
): QueueBindingPort<T> {
  return {
    jurisdiction,
    send: (body: T) => queue.send(body),
  };
}
