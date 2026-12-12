/**
 * Gate 1 FactoryOrchestratorWorker entry point (`export default { fetch, queue }`,
 * named exports `FactoryRunWorkflow` & `MainGuardDO`).
 *
 * Security & observability invariants:
 * - Pinned `WORKER_ORIGIN` verification (`404` on mismatch).
 * - Streaming `readCapped()` body limit (`64 KB` callbacks, `16 KB` main-guard)
 *   protecting against chunked transfer bodies without `Content-Length`.
 * - Strict auth-before-lookup ordering on `/v1/callbacks/stage` (prevents 404 oracles).
 * - Exact `executionEpoch === currentExecutionEpoch` check + callback inbox dedup +
 *   `409 run_already_terminal` on late callbacks.
 * - Allowlisted Sentry-compatible structured error telemetry (never echoes secrets/PII).
 */

import {
  GuardRefusalError,
  assertMinimalOrchestratorPayload,
  type CompoundingMessage,
  type OrchestratorProvider,
  type RunState,
  type RunStateRepository,
  type TelemetryEvent,
  type TelemetrySink,
} from "./contracts.ts";
import {
  CloudflareR2ArtifactStore,
  processCompoundingBatch,
  type QueueBatchPort,
  type QueueBindingPort,
  type R2BucketPort,
} from "./compounding-pipeline.ts";
import { MainGuardDO, type MainGuardDONamespace } from "./main-guard-do.ts";
import {
  BoundedNonceStore,
  FactoryRunWorkflow,
  verifyCanonicalHmacHeader,
} from "./workflow.ts";

export { FactoryRunWorkflow, MainGuardDO };

const CALLBACK_MAX_BYTES = 64 * 1024;
const MAIN_GUARD_MAX_BYTES = 16 * 1024;
const TERMINAL_RUN_STATUSES: ReadonlySet<RunState["status"]> = new Set([
  "succeeded",
  "failed",
  "timed_out",
  "cancelled",
]);

export interface FactoryWorkerEnv {
  readonly WORKER_ORIGIN: string;
  readonly CALLBACK_HMAC_SECRET: string;
  readonly MAIN_GUARD_INTERNAL_SECRET: string;
  readonly orchestrator?: OrchestratorProvider;
  readonly runRepo?: RunStateRepository;
  readonly mainGuardNamespace?: MainGuardDONamespace;
  readonly compoundingQueue?: QueueBindingPort<CompoundingMessage>;
  readonly artifactBucket?: R2BucketPort;
  readonly telemetry?: TelemetrySink;
  readonly nowMs?: () => number;
}

/** Allowlisted Sentry-compatible event builder (mirrors apps/keyward/worker/src/telemetry.js). */
export function buildSentryCompatibleEvent(event: TelemetryEvent, nowMs: number): Readonly<{
  readonly event_id: string;
  readonly timestamp: number;
  readonly platform: "javascript";
  readonly logger: "factory-orchestrator";
  readonly level: TelemetryEvent["level"];
  readonly tags: Readonly<Record<string, string>>;
  readonly extra: Readonly<Record<string, string | number | boolean>>;
}> {
  const tags: Record<string, string> = {
    component: "factory-orchestrator",
    event: event.event.slice(0, 100),
  };
  if (event.reason !== undefined) tags["reason"] = event.reason.slice(0, 100);
  if (event.surface !== undefined) tags["surface"] = event.surface.slice(0, 64);

  const extra: Record<string, string | number | boolean> = {};
  if (event.runId !== undefined) extra["runId"] = event.runId.slice(0, 64);
  if (event.repoId !== undefined) extra["repoId"] = event.repoId.slice(0, 64);
  if (event.tenantId !== undefined) extra["tenantId"] = event.tenantId.slice(0, 64);
  if (event.extra !== undefined) {
    for (const [k, v] of Object.entries(event.extra)) {
      extra[k] = typeof v === "string" ? v.slice(0, 128) : v;
    }
  }

  return {
    event_id: crypto.randomUUID().replace(/-/g, ""),
    timestamp: nowMs / 1000,
    platform: "javascript",
    logger: "factory-orchestrator",
    level: event.level,
    tags,
    extra,
  };
}

/**
 * Reads a request body stream up to `maxBytes` without buffering unbounded chunked payloads.
 */
export async function readCapped(
  request: Request,
  maxBytes: number,
): Promise<{ readonly ok: true; readonly bytes: Uint8Array } | { readonly ok: false; readonly reason: "payload_too_large" }> {
  const contentLengthHeader = request.headers.get("content-length");
  if (contentLengthHeader !== null) {
    const parsedLen = Number.parseInt(contentLengthHeader, 10);
    if (Number.isFinite(parsedLen) && parsedLen > maxBytes) {
      return { ok: false, reason: "payload_too_large" };
    }
  }

  const stream = request.body;
  if (stream === null) {
    return { ok: true, bytes: new Uint8Array(0) };
  }

  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;

  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value === undefined) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        return { ok: false, reason: "payload_too_large" };
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, bytes: merged };
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

/**
 * Creates a self-contained Worker fetch/queue handler bound to an isolated nonce store
 * and callback deduplication inbox.
 */
export function createWorkerFetchHandler(env: FactoryWorkerEnv): {
  fetch(request: Request): Promise<Response>;
  queue(batch: QueueBatchPort<CompoundingMessage>): Promise<void>;
} {
  const callbackNonceStore = new BoundedNonceStore(10_000);
  const processedCallbacks = new Set<string>();
  const nowMs = env.nowMs ?? (() => Date.now());

  const emitTelemetry = (ev: TelemetryEvent): void => {
    env.telemetry?.emit(ev);
  };

  return {
    async fetch(request: Request): Promise<Response> {
      const url = new URL(request.url);
      if (url.origin !== env.WORKER_ORIGIN) {
        return jsonResponse({ reason: "origin_not_found" }, 404);
      }

      switch (url.pathname) {
        case "/health": {
          if (request.method !== "GET") {
            return jsonResponse({ reason: "method_not_allowed" }, 405);
          }
          return jsonResponse({
            status: "ok",
            surface: "factory-orchestrator-gate1",
            mode: "contract-harness",
          });
        }

        case "/v1/callbacks/stage": {
          if (request.method !== "POST") {
            return jsonResponse({ reason: "method_not_allowed" }, 405);
          }

          const read = await readCapped(request, CALLBACK_MAX_BYTES);
          if (!read.ok) {
            emitTelemetry({
              event: "callback_refusal",
              level: "warning",
              reason: read.reason,
              surface: "worker_callback",
            });
            return jsonResponse({ reason: read.reason }, 413);
          }

          // Auth-before-lookup: verify HMAC before querying RunStateRepository.
          const opKey = request.headers.get("soleur-op-key") ?? "";
          const headerEpoch = request.headers.get("x-soleur-execution-epoch") ?? "";
          const auth = await verifyCanonicalHmacHeader({
            secret: env.CALLBACK_HMAC_SECRET,
            direction: "runner-to-worker",
            method: "POST",
            path: url.pathname,
            timestampSec: request.headers.get("x-soleur-timestamp") ?? "",
            nonce: request.headers.get("x-soleur-nonce") ?? "",
            opKey,
            executionEpoch: headerEpoch,
            bodyBytes: read.bytes,
            signatureHex: request.headers.get("x-soleur-signature") ?? "",
            nowMs: nowMs(),
            nonceStore: callbackNonceStore,
          });
          if (!auth.ok) {
            emitTelemetry({
              event: "callback_refusal",
              level: "error",
              reason: auth.reason,
              surface: "worker_callback",
            });
            return jsonResponse({ reason: auth.reason }, 401);
          }

          let parsed: unknown;
          try {
            parsed = JSON.parse(new TextDecoder().decode(read.bytes));
          } catch {
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          let cleanPayload;
          try {
            cleanPayload = assertMinimalOrchestratorPayload(parsed, "workflow", env.telemetry);
          } catch (err) {
            if (err instanceof GuardRefusalError) {
              return jsonResponse({ reason: err.reason }, err.statusCode);
            }
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          if (env.runRepo === undefined || env.orchestrator === undefined) {
            return jsonResponse({ reason: "orchestrator_not_configured" }, 503);
          }

          const run = await env.runRepo.getRun(cleanPayload.runId);
          if (run === null) {
            return jsonResponse({ reason: "run_not_found" }, 404);
          }

          if (TERMINAL_RUN_STATUSES.has(run.status)) {
            emitTelemetry({
              event: "callback_refusal",
              level: "warning",
              reason: "run_already_terminal",
              surface: "worker_callback",
              runId: run.runId,
            });
            return jsonResponse({ reason: "run_already_terminal" }, 409);
          }

          // Exact executionEpoch === currentExecutionEpoch equality (rejects both stale and future epochs).
          if (
            cleanPayload.executionEpoch === undefined ||
            cleanPayload.executionEpoch !== run.executionEpoch ||
            String(cleanPayload.executionEpoch) !== headerEpoch
          ) {
            emitTelemetry({
              event: "callback_refusal",
              level: "warning",
              reason: "stale_execution_epoch",
              surface: "worker_callback",
              runId: run.runId,
            });
            return jsonResponse({ reason: "stale_execution_epoch" }, 409);
          }

          const dedupKey = `${run.runId}:${cleanPayload.opKey ?? opKey}:${cleanPayload.executionEpoch}`;
          if (processedCallbacks.has(dedupKey)) {
            return jsonResponse({ accepted: true, deduplicated: true }, 200);
          }

          await env.orchestrator.deliverEvent({
            runId: run.runId,
            domainEventType: "stage.completed",
            payload: cleanPayload,
          });
          processedCallbacks.add(dedupKey);
          return jsonResponse({ accepted: true, deduplicated: false }, 202);
        }

        default: {
          if (url.pathname.startsWith("/v1/main-guard/")) {
            if (request.method !== "POST") {
              return jsonResponse({ reason: "method_not_allowed" }, 405);
            }
            const read = await readCapped(request, MAIN_GUARD_MAX_BYTES);
            if (!read.ok) {
              return jsonResponse({ reason: read.reason }, 413);
            }
            if (env.mainGuardNamespace === undefined) {
              return jsonResponse({ reason: "main_guard_not_configured" }, 503);
            }
            const repoId = request.headers.get("x-soleur-repo-id") ?? "";
            if (repoId.length === 0) {
              return jsonResponse({ reason: "invalid_segment_id" }, 400);
            }
            const euNs = env.mainGuardNamespace.jurisdiction("eu");
            const stub = euNs.get(euNs.idFromName(repoId));
            const bodyCopy = new Uint8Array(new ArrayBuffer(read.bytes.byteLength));
            bodyCopy.set(read.bytes);
            return stub.fetch(
              new Request(`https://do.internal${url.pathname}`, {
                method: "POST",
                headers: request.headers,
                body: bodyCopy,
              }),
            );
          }
          return jsonResponse({ reason: "not_found" }, 404);
        }
      }
    },

    async queue(batch: QueueBatchPort<CompoundingMessage>): Promise<void> {
      if (env.artifactBucket === undefined) {
        return;
      }
      const sink: TelemetrySink = env.telemetry ?? { emit: () => undefined };
      const store = new CloudflareR2ArtifactStore(env.artifactBucket, sink, nowMs);
      await processCompoundingBatch(batch, {
        artifactStore: store,
        telemetry: sink,
        monthlyBudgetRemainingUsd: 10,
        synthesize: async (envelope) =>
          JSON.stringify({ runId: envelope.runId, summary: "compounded_learning" }),
      });
    },
  };
}

/** Standard Cloudflare Worker module export. */
export default {
  async fetch(request: Request, env: FactoryWorkerEnv): Promise<Response> {
    return createWorkerFetchHandler(env).fetch(request);
  },
  async queue(batch: QueueBatchPort<CompoundingMessage>, env: FactoryWorkerEnv): Promise<void> {
    return createWorkerFetchHandler(env).queue(batch);
  },
};
