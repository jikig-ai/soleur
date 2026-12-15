/**
 * Gate 1 FactoryOrchestratorWorker entry point (`export default { fetch, queue }`,
 * named exports `FactoryRunWorkflow` & `MainGuardDO`).
 *
 * Security & observability invariants:
 * - Pinned `WORKER_ORIGIN` verification (`404` on mismatch).
 * - Streaming `readCapped()` body limit (`64 KB` callbacks, `16 KB` main-guard)
 *   protecting against chunked transfer bodies without `Content-Length`.
 * - Strict auth-before-lookup ordering on `/v1/callbacks/stage` and Worker-edge
 *   HMAC verification before `idFromName(repoId)` on `/v1/main-guard/*`.
 * - Exact `executionEpoch === currentExecutionEpoch` + full run ownership check
 *   (`tenantId`, `projectId`, `stage`, `stageAttempt`, `opKey`), synchronous
 *   in-flight + bounded callback inbox dedup, and `409 run_already_terminal`.
 * - Allowlisted Sentry-compatible structured error telemetry (wired by default
 *   when `env.telemetry` is omitted; never echoes secrets/PII).
 */

import {
  FORBIDDEN_PROTO_KEYS,
  GuardRefusalError,
  UTF8_DECODER,
  assertMinimalOrchestratorPayload,
  assertSegmentId,
  isRecord,
  readCapped,
  type CompoundingMessage,
  type MinimalOrchestratorEnvelope,
  type OrchestratorProvider,
  type RunState,
  type RunStateRepository,
  type TelemetryEvent,
  type TelemetrySink,
  type TenantManifestExportOptions,
} from "./contracts.ts";
import {
  createDurableNonceStoreAdapter,
  type DurableCallbackInboxPort,
} from "./cf-adapters.ts";
import {
  CloudflareR2ArtifactStore,
  PRIVACY_HMAC_DOMAIN,
  processCompoundingBatch,
  type QueueBatchPort,
  type QueueBindingPort,
  type R2BucketPort,
} from "./compounding-pipeline.ts";
import { MAIN_GUARD_HMAC_DOMAIN, MainGuardDO, type MainGuardDONamespace } from "./main-guard-do.ts";
import { buildSentryCompatibleEvent, createDefaultSentrySink } from "./telemetry.ts";
import {
  BoundedNonceStore,
  FactoryRunWorkflow,
  verifyCanonicalHmacHeader,
} from "./workflow.ts";

export { FactoryRunWorkflow, MainGuardDO, buildSentryCompatibleEvent, readCapped };

const CALLBACK_MAX_BYTES = 64 * 1024;
const MAIN_GUARD_MAX_BYTES = 16 * 1024;
const PRIVACY_MAX_BYTES = 16 * 1024;
const CALLBACK_DEDUP_TTL_MS = 24 * 60 * 60 * 1000;
const EXPORT_MANIFEST_ALLOWED_BODY_KEYS: ReadonlySet<string> = new Set(["maxItems", "cursor"]);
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
  readonly durableInbox?: DurableCallbackInboxPort;
  readonly telemetry?: TelemetrySink;
  readonly nowMs?: () => number;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json",
      "cache-control": "no-store",
    },
  });
}

type PrivacyAction = "erase" | "export-manifest";

/**
 * Strict 6-segment route matcher for `/v1/privacy/tenants/<rawTenantId>/(erase|export-manifest)`.
 * Deliberately skips `decodeURIComponent` so percent-encoded traversal segments fail `assertSegmentId`.
 */
function parsePrivacyRoute(
  pathname: string,
): { readonly rawTenantId: string; readonly action: PrivacyAction } | null {
  const segments = pathname.split("/");
  if (
    segments.length !== 6 ||
    segments[0] !== "" ||
    segments[1] !== "v1" ||
    segments[2] !== "privacy" ||
    segments[3] !== "tenants"
  ) {
    return null;
  }
  const rawTenantId = segments[4];
  const action = segments[5];
  if (
    rawTenantId === undefined ||
    rawTenantId.length === 0 ||
    (action !== "erase" && action !== "export-manifest")
  ) {
    return null;
  }
  return { rawTenantId, action };
}

function hasRawDotSegment(rawUrl: string): boolean {
  const qIdx = rawUrl.indexOf("?");
  const beforeQuery = qIdx === -1 ? rawUrl : rawUrl.slice(0, qIdx);
  return beforeQuery.includes("/../") || beforeQuery.includes("/./") || beforeQuery.endsWith("/..") || beforeQuery.endsWith("/.");
}

function parseClosedPrivacyBody(
  bytes: Uint8Array,
  action: PrivacyAction,
): { readonly ok: true; readonly exportOptions: TenantManifestExportOptions } | { readonly ok: false } {
  if (bytes.byteLength === 0) {
    return { ok: true, exportOptions: {} };
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(UTF8_DECODER.decode(bytes));
  } catch {
    return { ok: false };
  }
  if (!isRecord(parsed)) {
    return { ok: false };
  }
  const proto: unknown = Object.getPrototypeOf(parsed);
  if (proto !== Object.prototype && proto !== null) {
    return { ok: false };
  }
  const keys = Object.getOwnPropertyNames(parsed);
  if (action === "erase") {
    return keys.length === 0 ? { ok: true, exportOptions: {} } : { ok: false };
  }
  for (const key of keys) {
    if (FORBIDDEN_PROTO_KEYS.has(key) || !EXPORT_MANIFEST_ALLOWED_BODY_KEYS.has(key)) {
      return { ok: false };
    }
  }
  let maxItems: number | undefined;
  if (parsed["maxItems"] !== undefined) {
    if (typeof parsed["maxItems"] !== "number") {
      return { ok: false };
    }
    maxItems = parsed["maxItems"];
  }
  let cursor: string | undefined;
  if (parsed["cursor"] !== undefined) {
    if (typeof parsed["cursor"] !== "string") {
      return { ok: false };
    }
    cursor = parsed["cursor"];
  }
  return {
    ok: true,
    exportOptions: {
      ...(maxItems !== undefined ? { maxItems } : {}),
      ...(cursor !== undefined ? { cursor } : {}),
    },
  };
}

interface WorkerRuntimeState {
  readonly callbackNonceStore: BoundedNonceStore;
  readonly mainGuardEdgeNonceStore: BoundedNonceStore;
  readonly privacyNonceStore: BoundedNonceStore;
  readonly processedCallbacks: BoundedNonceStore;
  readonly inFlightCallbacks: Set<string>;
}

function createWorkerRuntimeState(): WorkerRuntimeState {
  return {
    callbackNonceStore: new BoundedNonceStore(10_000),
    mainGuardEdgeNonceStore: new BoundedNonceStore(10_000),
    privacyNonceStore: new BoundedNonceStore(10_000),
    processedCallbacks: new BoundedNonceStore(10_000),
    inFlightCallbacks: new Set<string>(),
  };
}

function buildWorkerHandler(
  env: FactoryWorkerEnv,
  state: WorkerRuntimeState,
): {
  fetch(request: Request): Promise<Response>;
  queue(batch: QueueBatchPort<CompoundingMessage>): Promise<void>;
} {
  const nowMs = env.nowMs ?? (() => Date.now());
  const sink: TelemetrySink = env.telemetry ?? createDefaultSentrySink(nowMs);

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
            surface: "factory-orchestrator-gate2",
            mode: "staging-qualified",
          });
        }

        case "/v1/callbacks/stage": {
          if (request.method !== "POST") {
            return jsonResponse({ reason: "method_not_allowed" }, 405);
          }

          const read = await readCapped(request, CALLBACK_MAX_BYTES);
          if (!read.ok) {
            sink.emit({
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
          const currentNowMs = nowMs();
          const callbackNonceStore =
            env.durableInbox !== undefined
              ? createDurableNonceStoreAdapter(env.durableInbox, "callback")
              : state.callbackNonceStore;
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
            nowMs: currentNowMs,
            nonceStore: callbackNonceStore,
          });
          if (!auth.ok) {
            sink.emit({
              event: "callback_refusal",
              level: "error",
              reason: auth.reason,
              surface: "worker_callback",
            });
            return jsonResponse({ reason: auth.reason }, 401);
          }

          if (opKey.length === 0) {
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          let parsed: unknown;
          try {
            parsed = JSON.parse(UTF8_DECODER.decode(read.bytes));
          } catch {
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          let cleanPayload: MinimalOrchestratorEnvelope;
          try {
            cleanPayload = assertMinimalOrchestratorPayload(parsed, "workflow", sink);
          } catch (err) {
            if (err instanceof GuardRefusalError) {
              return jsonResponse({ reason: err.reason }, err.statusCode);
            }
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          if (cleanPayload.opKey !== undefined && cleanPayload.opKey !== opKey) {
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
            sink.emit({
              event: "callback_refusal",
              level: "warning",
              reason: "run_already_terminal",
              surface: "worker_callback",
              runId: run.runId,
            });
            return jsonResponse({ reason: "run_already_terminal" }, 409);
          }

          // Exact executionEpoch === currentExecutionEpoch equality + full run ownership check.
          if (
            cleanPayload.executionEpoch === undefined ||
            cleanPayload.executionEpoch !== run.executionEpoch ||
            String(cleanPayload.executionEpoch) !== headerEpoch ||
            cleanPayload.tenantId !== run.tenantId ||
            cleanPayload.projectId !== run.projectId ||
            (cleanPayload.stage !== undefined && cleanPayload.stage !== run.stage) ||
            (cleanPayload.stageAttempt !== undefined && cleanPayload.stageAttempt !== run.stageAttempt)
          ) {
            sink.emit({
              event: "callback_refusal",
              level: "warning",
              reason: "stale_execution_epoch",
              surface: "worker_callback",
              runId: run.runId,
            });
            return jsonResponse({ reason: "stale_execution_epoch" }, 409);
          }

          const dedupKey = `${run.runId}:${opKey}:${cleanPayload.executionEpoch}`;
          if (env.durableInbox !== undefined) {
            const claim = await env.durableInbox.claimCallback(dedupKey, currentNowMs, 60_000);
            if (claim === "duplicate") {
              return jsonResponse({ accepted: true, deduplicated: true }, 200);
            }
            let delivered = false;
            try {
              await env.orchestrator.deliverEvent({
                runId: run.runId,
                domainEventType: "stage.completed",
                payload: cleanPayload,
              });
              delivered = true;
            } catch (err) {
              try {
                await env.durableInbox.releaseCallbackClaim(dedupKey);
              } catch {
                // Never mask original deliverEvent error if release RPC also fails.
              }
              throw err;
            }
            if (delivered) {
              await env.durableInbox.completeCallback(dedupKey, currentNowMs, CALLBACK_DEDUP_TTL_MS);
            }
            return jsonResponse({ accepted: true, deduplicated: false }, 202);
          }

          if (
            state.inFlightCallbacks.has(dedupKey) ||
            state.processedCallbacks.has(dedupKey, currentNowMs)
          ) {
            return jsonResponse({ accepted: true, deduplicated: true }, 200);
          }

          // Synchronously claim in-flight key before awaiting deliverEvent to close concurrent TOCTOU race.
          state.inFlightCallbacks.add(dedupKey);
          try {
            await env.orchestrator.deliverEvent({
              runId: run.runId,
              domainEventType: "stage.completed",
              payload: cleanPayload,
            });
            state.processedCallbacks.record(dedupKey, currentNowMs, CALLBACK_DEDUP_TTL_MS);
            return jsonResponse({ accepted: true, deduplicated: false }, 202);
          } finally {
            state.inFlightCallbacks.delete(dedupKey);
          }
        }

        default: {
          if (url.pathname.startsWith("/v1/privacy/")) {
            const privacyRoute = parsePrivacyRoute(url.pathname);
            if (
              privacyRoute === null ||
              url.search !== "" ||
              request.url.includes("?") ||
              hasRawDotSegment(request.url)
            ) {
              return jsonResponse({ reason: "not_found" }, 404);
            }
            if (request.method !== "POST") {
              return jsonResponse({ reason: "method_not_allowed" }, 405);
            }
            if (env.MAIN_GUARD_INTERNAL_SECRET.length === 0) {
              return jsonResponse({ reason: "privacy_not_configured" }, 503);
            }

            const read = await readCapped(request, PRIVACY_MAX_BYTES);
            const routeTag =
              privacyRoute.action === "erase" ? "privacy_erase" : "privacy_export_manifest";
            if (!read.ok) {
              sink.emit({
                event: "privacy_payload_refusal",
                level: "warning",
                reason: read.reason,
                surface: "privacy_api",
                extra: { route: routeTag },
              });
              return jsonResponse({ reason: read.reason }, 413);
            }

            // Auth-before-lookup: verify directional PRIVACY_HMAC_DOMAIN HMAC before validating tenantId or touching R2.
            const privacyNonceStore =
              env.durableInbox !== undefined
                ? createDurableNonceStoreAdapter(env.durableInbox, "privacy")
                : state.privacyNonceStore;
            const privacyAuth = await verifyCanonicalHmacHeader({
              domain: PRIVACY_HMAC_DOMAIN,
              secret: env.MAIN_GUARD_INTERNAL_SECRET,
              direction: "control-plane-to-worker",
              method: "POST",
              path: url.pathname,
              timestampSec: request.headers.get("x-soleur-timestamp") ?? "",
              nonce: request.headers.get("x-soleur-nonce") ?? "",
              opKey: request.headers.get("soleur-op-key") ?? "",
              executionEpoch: request.headers.get("x-soleur-execution-epoch") ?? "0",
              bodyBytes: read.bytes,
              signatureHex: request.headers.get("x-soleur-signature") ?? "",
              nowMs: nowMs(),
              nonceStore: privacyNonceStore,
            });
            if (!privacyAuth.ok) {
              sink.emit({
                event: "privacy_auth_refusal",
                level: "error",
                reason: privacyAuth.reason,
                surface: "privacy_api",
                extra: { route: routeTag },
              });
              return jsonResponse({ reason: privacyAuth.reason }, 401);
            }

            let tenantId: string;
            try {
              tenantId = assertSegmentId(privacyRoute.rawTenantId, "tenantId");
            } catch (err) {
              if (err instanceof GuardRefusalError) {
                return jsonResponse({ reason: err.reason }, err.statusCode);
              }
              return jsonResponse({ reason: "invalid_segment_id" }, 400);
            }

            const parsedBody = parseClosedPrivacyBody(read.bytes, privacyRoute.action);
            if (!parsedBody.ok) {
              return jsonResponse({ reason: "invalid_envelope_value" }, 400);
            }

            if (env.artifactBucket === undefined) {
              return jsonResponse({ reason: "artifact_bucket_not_configured" }, 503);
            }

            try {
              const store = new CloudflareR2ArtifactStore(env.artifactBucket, sink, nowMs);
              if (privacyRoute.action === "erase") {
                const purge = await store.purgeTenantArtifacts(tenantId);
                if (!purge.verifiedEmpty) {
                  return jsonResponse(
                    {
                      status: "incomplete",
                      reason: "art17_purge_incomplete",
                      tenantId,
                      deletedCount: purge.deletedCount,
                      pagesScanned: purge.pagesScanned,
                      verifiedEmpty: false,
                      tombstoneInstalled: true,
                    },
                    503,
                  );
                }
                return jsonResponse(
                  {
                    status: "erased",
                    tenantId,
                    deletedCount: purge.deletedCount,
                    pagesScanned: purge.pagesScanned,
                    verifiedEmpty: true,
                    tombstoneInstalled: true,
                  },
                  200,
                );
              }
              const manifest = await store.exportTenantManifest(tenantId, parsedBody.exportOptions);
              return jsonResponse(manifest, 200);
            } catch (err) {
              if (err instanceof GuardRefusalError) {
                return jsonResponse({ reason: err.reason }, err.statusCode);
              }
              throw err;
            }
          }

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

            let repoId: string;
            try {
              repoId = assertSegmentId(request.headers.get("x-soleur-repo-id") ?? "", "repoId");
            } catch (err) {
              if (err instanceof GuardRefusalError) {
                return jsonResponse({ reason: err.reason }, err.statusCode);
              }
              return jsonResponse({ reason: "invalid_segment_id" }, 400);
            }

            // Verify internal HMAC + repo-bound path at Worker edge BEFORE idFromName(repoId)
            // to prevent unauthenticated attackers from triggering arbitrary DO wakeups.
            if (!url.pathname.startsWith(`/v1/main-guard/${repoId}/`)) {
              return jsonResponse({ reason: "invalid_segment_id" }, 400);
            }
            const edgeNonceStore =
              env.durableInbox !== undefined
                ? createDurableNonceStoreAdapter(env.durableInbox, "main_guard_edge")
                : state.mainGuardEdgeNonceStore;
            const edgeAuth = await verifyCanonicalHmacHeader({
              domain: MAIN_GUARD_HMAC_DOMAIN,
              secret: env.MAIN_GUARD_INTERNAL_SECRET,
              direction: "worker-to-do",
              method: "POST",
              path: url.pathname,
              timestampSec: request.headers.get("x-soleur-timestamp") ?? "",
              nonce: request.headers.get("x-soleur-nonce") ?? "",
              opKey: request.headers.get("soleur-op-key") ?? "",
              executionEpoch: request.headers.get("x-soleur-execution-epoch") ?? "0",
              bodyBytes: read.bytes,
              signatureHex: request.headers.get("x-soleur-signature") ?? "",
              nowMs: nowMs(),
              nonceStore: edgeNonceStore,
            });
            if (!edgeAuth.ok) {
              sink.emit({
                event: "main_guard_edge_auth_refusal",
                level: "error",
                reason: edgeAuth.reason,
                surface: "main_guard_do",
                repoId,
              });
              return jsonResponse({ reason: edgeAuth.reason }, 401);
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
        sink.emit({
          event: "artifact_bucket_not_configured",
          level: "error",
          reason: "artifact_bucket_not_configured",
          surface: "r2_artifact_store",
          extra: { messageCount: batch.messages.length },
        });
        for (const msg of batch.messages) {
          msg.retry({ delaySeconds: 30 * msg.attempts });
        }
        return;
      }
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

/**
 * Creates a self-contained Worker fetch/queue handler bound to an isolated nonce store
 * and callback deduplication inbox (for deterministic unit/integration tests).
 */
export function createWorkerFetchHandler(env: FactoryWorkerEnv): {
  fetch(request: Request): Promise<Response>;
  queue(batch: QueueBatchPort<CompoundingMessage>): Promise<void>;
} {
  return buildWorkerHandler(env, createWorkerRuntimeState());
}

/**
 * Isolate-scoped state shared across invocations of the default Worker module export,
 * preventing replay/dedup reset on every incoming request.
 * Note (Gate 2): cross-isolate replay & callback dedup moves to durable DO/Postgres storage.
 */
const DEFAULT_ISOLATE_STATE: WorkerRuntimeState = createWorkerRuntimeState();

/** Standard Cloudflare Worker module export. */
export default {
  async fetch(request: Request, env: FactoryWorkerEnv): Promise<Response> {
    return buildWorkerHandler(env, DEFAULT_ISOLATE_STATE).fetch(request);
  },
  async queue(batch: QueueBatchPort<CompoundingMessage>, env: FactoryWorkerEnv): Promise<void> {
    return buildWorkerHandler(env, DEFAULT_ISOLATE_STATE).queue(batch);
  },
};
