/**
 * ADR-344 FactoryOrchestratorWorker entry point (`export default { fetch, queue }`,
 * named exports `FactoryRunWorkflow` & `MainGuardDO`).
 *
 * Security & observability invariants:
 * - Pinned `WORKER_ORIGIN` verification (`404` on mismatch).
 * - Streaming `readCapped()` body limit (`64 KB` callbacks, `16 KB` main-guard & privacy)
 *   protecting against chunked transfer bodies without `Content-Length`.
 * - Strict auth-before-lookup ordering on `/v1/callbacks/stage`, `/v1/privacy/*`
 *   (dedicated `PRIVACY_HMAC_SECRET`, fail-closed `503` when absent), and
 *   Worker-edge HMAC verification before `idFromName(repoId)` on `/v1/main-guard/*`.
 * - Exact `executionEpoch === currentExecutionEpoch` + full run ownership check
 *   (`tenantId`, `projectId`, `stage`, `stageAttempt`, `opKey`), fail-closed
 *   `isTenantErased()` check (`410 tenant_erased`), synchronous in-flight +
 *   bounded callback inbox dedup, and `409 run_already_terminal`.
 * - Allowlisted structured error/audit telemetry (wired by default when
 *   `env.telemetry` is omitted; never echoes secrets or raw `tenantId` on privacy paths).
 */

import {
  FORBIDDEN_PROTO_KEYS,
  GuardRefusalError,
  RAW_DOT_SEGMENT_RE,
  TERMINAL_RUN_STATUSES,
  UTF8_DECODER,
  assertHashedCallbackPayload,
  assertMinimalOrchestratorPayload,
  assertSegmentId,
  isRecord,
  readCapped,
  type CompoundingMessage,
  type GuardRefusalReason,
  type OrchestratorProvider,
  type PrivacyEraseResponse,
  type RunStateRepository,
  type StageCallbackPayload,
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
  processCompoundingBatch,
  sha256HexString,
  type QueueBatchPort,
  type QueueBindingPort,
  type R2BucketPort,
} from "./compounding-pipeline.ts";
import { MAIN_GUARD_HMAC_DOMAIN, MainGuardDO, type MainGuardDONamespace } from "./main-guard-do.ts";
import { buildSentryCompatibleEvent, createDefaultSentrySink } from "./telemetry.ts";
import { FactoryRunWorkflow, type DispatchMode } from "./workflow.ts";
import { scheduleRunnerPurge, type RunnerPurgeBindingPort } from "./runner-purge-workflow.ts";
import {
  BoundedNonceStore,
  projectIdHash as hashProjectId,
  tenantIdHash as hashTenantId,
  verifyCanonicalHmacHeader,
} from "../../contract/canonical-hmac.ts";

/** Dedicated cryptographic HMAC domain for Worker privacy endpoints (EC-4). */
export const PRIVACY_HMAC_DOMAIN = "soleur-factory/v1/privacy";

export { FactoryRunWorkflow, MainGuardDO, buildSentryCompatibleEvent, readCapped };

const CALLBACK_MAX_BYTES = 64 * 1024;
const MAIN_GUARD_MAX_BYTES = 16 * 1024;
const PRIVACY_MAX_BYTES = 16 * 1024;
const CALLBACK_DEDUP_TTL_MS = 24 * 60 * 60 * 1000;
const EXPORT_MANIFEST_ALLOWED_BODY_KEYS: ReadonlySet<string> = new Set(["maxItems", "cursor"]);

export interface FactoryWorkerEnv {
  readonly WORKER_ORIGIN: string;
  readonly CALLBACK_HMAC_SECRET: string;
  readonly MAIN_GUARD_INTERNAL_SECRET: string;
  readonly PRIVACY_HMAC_SECRET?: string;
  readonly requireRunRepoForErase?: boolean;
  readonly orchestrator?: OrchestratorProvider;
  readonly runRepo?: RunStateRepository;
  readonly mainGuardNamespace?: MainGuardDONamespace;
  readonly compoundingQueue?: QueueBindingPort<CompoundingMessage>;
  readonly artifactBucket?: R2BucketPort;
  readonly durableInbox?: DurableCallbackInboxPort;
  readonly telemetry?: TelemetrySink;
  readonly nowMs?: () => number;
  /**
   * The resolved dispatch mode (`resolveDispatchModeName`), reported by `/health`. In
   * `hetzner_tunnel` mode stage callbacks carry `tenantIdHash` / `projectIdHash` and a required
   * `stageAttempt` (F1, F21). Absent means `staging_sink`.
   */
  readonly dispatchMode?: DispatchMode | "unresolved";
  /**
   * Runner purge scheduling (F6): absent when no runner purge config resolves (nothing is
   * scheduled); `misconfigured` when a runner binding exists but fails resolution (erase answers
   * `art17_purge_incomplete` 503 with phase `runner_purge_schedule`).
   */
  readonly runnerPurge?:
    | { readonly kind: "configured"; readonly binding: RunnerPurgeBindingPort }
    | { readonly kind: "misconfigured"; readonly reason: string };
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
  const hIdx = rawUrl.indexOf("#");
  const cut =
    qIdx === -1 ? hIdx : hIdx === -1 ? qIdx : Math.min(qIdx, hIdx);
  const pathPart = cut === -1 ? rawUrl : rawUrl.slice(0, cut);
  const schemeEnd = pathPart.indexOf("://");
  const afterScheme = schemeEnd === -1 ? 0 : schemeEnd + 3;
  const slashIdx = pathPart.indexOf("/", afterScheme);
  const backIdx = pathPart.indexOf("\\", afterScheme);
  const pathStart =
    slashIdx === -1 ? backIdx : backIdx === -1 ? slashIdx : Math.min(slashIdx, backIdx);
  if (pathStart === -1) return false;
  return RAW_DOT_SEGMENT_RE.test(pathPart.slice(pathStart));
}

function parseClosedPrivacyBody(
  bytes: Uint8Array,
  action: PrivacyAction,
):
  | { readonly ok: true; readonly exportOptions: TenantManifestExportOptions }
  | { readonly ok: false; readonly reason: GuardRefusalReason; readonly field?: string } {
  if (bytes.byteLength === 0) {
    return { ok: true, exportOptions: {} };
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(UTF8_DECODER.decode(bytes));
  } catch {
    return { ok: false, reason: "invalid_envelope_value" };
  }
  if (!isRecord(parsed)) {
    return { ok: false, reason: "invalid_envelope_value" };
  }
  const keys = Object.getOwnPropertyNames(parsed);
  for (const key of keys) {
    if (FORBIDDEN_PROTO_KEYS.has(key)) {
      return { ok: false, reason: "prototype_pollution_refused" };
    }
  }
  switch (action) {
    case "erase":
      return keys.length === 0
        ? { ok: true, exportOptions: {} }
        : { ok: false, reason: "unknown_envelope_field_refused" };
    case "export-manifest": {
      for (const key of keys) {
        if (!EXPORT_MANIFEST_ALLOWED_BODY_KEYS.has(key)) {
          return { ok: false, reason: "unknown_envelope_field_refused" };
        }
      }
      let maxItems: number | undefined;
      if (parsed["maxItems"] !== undefined) {
        if (typeof parsed["maxItems"] !== "number") {
          return { ok: false, reason: "invalid_envelope_value", field: "maxItems" };
        }
        maxItems = parsed["maxItems"];
      }
      let cursor: string | undefined;
      if (parsed["cursor"] !== undefined) {
        if (typeof parsed["cursor"] !== "string") {
          return { ok: false, reason: "invalid_envelope_value", field: "cursor" };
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
    default: {
      const _exhaustive: never = action;
      throw new Error(`Unhandled privacy action: ${String(_exhaustive)}`);
    }
  }
}

function privacyRouteTag(action: PrivacyAction): string {
  switch (action) {
    case "erase":
      return "privacy_erase";
    case "export-manifest":
      return "privacy_export_manifest";
    default: {
      const _exhaustive: never = action;
      throw new Error(`Unhandled privacy action: ${String(_exhaustive)}`);
    }
  }
}

async function handlePrivacyRequest(
  request: Request,
  url: URL,
  env: FactoryWorkerEnv,
  state: WorkerRuntimeState,
  sink: TelemetrySink,
  nowMs: () => number,
): Promise<Response> {
  const privacyRoute = parsePrivacyRoute(url.pathname);
  if (
    privacyRoute === null ||
    request.url.includes("?") ||
    request.url.includes("#") ||
    hasRawDotSegment(request.url)
  ) {
    return jsonResponse({ reason: "not_found" }, 404);
  }
  if (request.method !== "POST") {
    return jsonResponse({ reason: "method_not_allowed" }, 405);
  }

  const routeTag = privacyRouteTag(privacyRoute.action);
  const privacySecret = env.PRIVACY_HMAC_SECRET;
  if (privacySecret === undefined || privacySecret.length === 0) {
    sink.emit({
      event: "privacy_not_configured",
      level: "error",
      reason: "privacy_not_configured",
      surface: "privacy_api",
      extra: { route: routeTag },
    });
    return jsonResponse({ reason: "privacy_not_configured" }, 503);
  }

  const read = await readCapped(request, PRIVACY_MAX_BYTES);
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

  try {
    // Auth-before-lookup: verify directional PRIVACY_HMAC_DOMAIN HMAC using dedicated
    // PRIVACY_HMAC_SECRET before validating tenantId or touching R2.
    const privacyNonceStore =
      env.durableInbox !== undefined
        ? createDurableNonceStoreAdapter(env.durableInbox, "privacy")
        : state.privacyNonceStore;
    const privacyAuth = await verifyCanonicalHmacHeader({
      domain: PRIVACY_HMAC_DOMAIN,
      secret: privacySecret,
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

    const tenantId = assertSegmentId(privacyRoute.rawTenantId, "tenantId");

    const parsedBody = parseClosedPrivacyBody(read.bytes, privacyRoute.action);
    if (!parsedBody.ok) {
      return jsonResponse(
        {
          reason: parsedBody.reason,
          ...(parsedBody.field !== undefined ? { field: parsedBody.field } : {}),
        },
        400,
      );
    }

    if (env.artifactBucket === undefined) {
      sink.emit({
        event: "artifact_bucket_not_configured",
        level: "error",
        reason: "artifact_bucket_not_configured",
        surface: "privacy_api",
        extra: { route: routeTag },
      });
      return jsonResponse({ reason: "artifact_bucket_not_configured" }, 503);
    }

    const store = new CloudflareR2ArtifactStore(env.artifactBucket, sink, nowMs);
    const tenantIdHash = await sha256HexString(tenantId);

    switch (privacyRoute.action) {
      case "erase": {
        if (
          env.requireRunRepoForErase === true &&
          (env.runRepo === undefined ||
            env.runRepo.canEraseTenant === undefined ||
            env.runRepo.listActiveRunsByTenant === undefined ||
            env.runRepo.eraseTenantState === undefined)
        ) {
          sink.emit({
            event: "run_repo_not_configured",
            level: "error",
            reason: "run_repo_not_configured",
            surface: "privacy_api",
            extra: { route: routeTag, tenantIdHash },
          });
          return jsonResponse({ reason: "run_repo_not_configured" }, 503);
        }

        // 0. Pre-flight memberless/allowlist check BEFORE writing a 30d tombstone,
        //    cancelling active Workflows, or wiping R2 artifacts (CLO L-G3P-2).
        if (env.runRepo?.canEraseTenant !== undefined) {
          let canErase: boolean;
          try {
            canErase = await env.runRepo.canEraseTenant(tenantId);
          } catch (err) {
            const errName = err instanceof Error ? err.name : typeof err;
            sink.emit({
              event: "art17_purge_incomplete",
              level: "error",
              reason: "art17_purge_incomplete",
              surface: "privacy_api",
              extra: { route: routeTag, tenantIdHash, phase: "postgres_erase", cause: "preflight_failed", errName },
            });
            return jsonResponse({ reason: "art17_purge_incomplete" }, 503);
          }
          if (!canErase) {
            sink.emit({
              event: "tenant_erase_refused",
              level: "warning",
              reason: "tenant_erase_refused",
              surface: "privacy_api",
              extra: { route: routeTag, tenantIdHash },
            });
            return jsonResponse({ reason: "tenant_erase_refused" }, 409);
          }
        }

        // 1. Install 30d tombstone FIRST so concurrent dispatches & callbacks fail closed.
        const tombstone = await store.installTenantTombstone(tenantId);

        const incompleteEraseResponse = (opts: {
          readonly phase: "runner_purge_schedule" | "cancel_runs" | "postgres_erase" | "r2_purge";
          readonly cause?: string;
          readonly errName?: string;
          readonly deletedCount: number;
          readonly pagesScanned: number;
          readonly tombstoneExpiresAtIso: string;
          readonly cancelledRunCount?: number;
          readonly postgresRowsDeleted?: number;
        }): Response => {
          sink.emit({
            event: "art17_purge_incomplete",
            level: "error",
            reason: "art17_purge_incomplete",
            surface: "privacy_api",
            extra: {
              route: routeTag,
              tenantIdHash,
              phase: opts.phase,
              ...(opts.cause !== undefined ? { cause: opts.cause } : {}),
              ...(opts.errName !== undefined ? { errName: opts.errName } : {}),
              ...(opts.cancelledRunCount !== undefined
                ? { cancelledRunCount: opts.cancelledRunCount }
                : {}),
              ...(opts.postgresRowsDeleted !== undefined
                ? { postgresRowsDeleted: opts.postgresRowsDeleted }
                : {}),
            },
          });
          const body: PrivacyEraseResponse = {
            status: "incomplete",
            reason: "art17_purge_incomplete",
            phase: opts.phase,
            tenantId,
            deletedCount: opts.deletedCount,
            pagesScanned: opts.pagesScanned,
            verifiedEmpty: false,
            tombstoneInstalled: true,
            tombstoneExpiresAtIso: opts.tombstoneExpiresAtIso,
            ...(opts.cancelledRunCount !== undefined
              ? { cancelledRunCount: opts.cancelledRunCount }
              : {}),
            ...(opts.postgresRowsDeleted !== undefined
              ? { postgresRowsDeleted: opts.postgresRowsDeleted }
              : {}),
          };
          return jsonResponse(body, 503);
        };

        // 1b. Schedule the runner purge right after the tombstone (F6), before the phases below,
        //     each of which can return 503 early. Params carry the hash only (F19).
        if (env.runnerPurge !== undefined) {
          if (env.runnerPurge.kind === "misconfigured") {
            return incompleteEraseResponse({
              phase: "runner_purge_schedule",
              cause: env.runnerPurge.reason,
              deletedCount: 0,
              pagesScanned: 0,
              tombstoneExpiresAtIso: tombstone.tombstoneExpiresAtIso,
            });
          }
          const scheduled = await scheduleRunnerPurge({
            binding: env.runnerPurge.binding,
            tenantIdHash,
            nowMs: nowMs(),
            telemetry: sink,
          });
          if (!scheduled.ok) {
            return incompleteEraseResponse({
              phase: "runner_purge_schedule",
              cause: scheduled.cause,
              errName: scheduled.errName,
              deletedCount: 0,
              pagesScanned: 0,
              tombstoneExpiresAtIso: tombstone.tombstoneExpiresAtIso,
            });
          }
        }

        let cancelledRunCount: number | undefined;
        let postgresRowsDeleted: number | undefined;

        // 2. If runRepo is bound, cancel active workflows in bounded chunks (under CF 1,000-subrequest
        //    cap and 6-connection pool) & erase Postgres rows.
        if (env.runRepo !== undefined) {
          let cancelled = 0;
          if (env.runRepo.listActiveRunsByTenant !== undefined) {
            const MAX_CANCEL_BATCHES = 1;
            const CANCEL_BATCH_SIZE = 50;
            const CANCEL_CONCURRENCY = 4;
            const seenRunIds = new Set<string>();
            let cancelIncomplete = false;
            let cancelCause: string | undefined;
            let cancelErrName: string | undefined;

            for (let batchIdx = 0; batchIdx < MAX_CANCEL_BATCHES; batchIdx += 1) {
              let activeRuns;
              try {
                activeRuns = await env.runRepo.listActiveRunsByTenant(tenantId, CANCEL_BATCH_SIZE);
              } catch (err) {
                cancelIncomplete = true;
                cancelCause = "list_active_runs_threw";
                cancelErrName = err instanceof Error ? err.name : typeof err;
                break;
              }
              if (activeRuns.length === 0) {
                break;
              }
              const orchestrator = env.orchestrator;
              if (orchestrator === undefined) {
                cancelIncomplete = true;
                cancelCause = "orchestrator_not_configured";
                break;
              }
              const batchTargets = activeRuns.filter((run) => {
                if (seenRunIds.has(run.runId)) return false;
                seenRunIds.add(run.runId);
                return true;
              });
              if (batchTargets.length === 0) {
                cancelIncomplete = true;
                cancelCause = "cancel_no_progress";
                break;
              }
              let progressed = false;
              for (let i = 0; i < batchTargets.length; i += CANCEL_CONCURRENCY) {
                const chunk = batchTargets.slice(i, i + CANCEL_CONCURRENCY);
                const settled = await Promise.allSettled(
                  chunk.map((run) => orchestrator.cancelRun(run.runId)),
                );
                for (const outcome of settled) {
                  if (outcome.status === "fulfilled") {
                    cancelled += 1;
                    progressed = true;
                  } else if (!cancelIncomplete) {
                    cancelIncomplete = true;
                    cancelCause = "cancel_run_threw";
                    cancelErrName =
                      outcome.reason instanceof Error
                        ? outcome.reason.name
                        : typeof outcome.reason;
                  }
                }
                if (cancelIncomplete) {
                  break;
                }
              }
              if (cancelIncomplete || !progressed) {
                cancelIncomplete = true;
                cancelCause ??= "cancel_no_progress";
                break;
              }
              if (batchIdx === MAX_CANCEL_BATCHES - 1) {
                try {
                  const remaining = await env.runRepo.listActiveRunsByTenant(tenantId, 1);
                  if (remaining.length > 0) {
                    cancelIncomplete = true;
                    cancelCause = "cancel_batch_cap_exceeded";
                  }
                } catch (err) {
                  cancelIncomplete = true;
                  cancelCause = "list_active_runs_threw";
                  cancelErrName = err instanceof Error ? err.name : typeof err;
                }
              }
            }

            if (cancelIncomplete) {
              return incompleteEraseResponse({
                phase: "cancel_runs",
                ...(cancelCause !== undefined ? { cause: cancelCause } : {}),
                ...(cancelErrName !== undefined ? { errName: cancelErrName } : {}),
                deletedCount: 0,
                pagesScanned: 0,
                tombstoneExpiresAtIso: tombstone.tombstoneExpiresAtIso,
                cancelledRunCount: cancelled,
              });
            }
          }
          cancelledRunCount = cancelled;

          if (env.runRepo.eraseTenantState !== undefined) {
            try {
              const pgRes = await env.runRepo.eraseTenantState(tenantId);
              postgresRowsDeleted = pgRes.deletedRuns + pgRes.deletedApprovals + pgRes.deletedIntents;
            } catch (err) {
              return incompleteEraseResponse({
                phase: "postgres_erase",
                cause: "postgres_erase_threw",
                errName: err instanceof Error ? err.name : typeof err,
                deletedCount: 0,
                pagesScanned: 0,
                tombstoneExpiresAtIso: tombstone.tombstoneExpiresAtIso,
                cancelledRunCount: cancelled,
              });
            }
          }
        }

        // 3. Purge R2 objects across all retention classes (reusing installed tombstone) & verify empty.
        let purge;
        try {
          purge = await store.purgeTenantArtifacts(tenantId, {
            skipTombstoneInstall: true,
            existingTombstoneExpiresAtIso: tombstone.tombstoneExpiresAtIso,
          });
        } catch (err) {
          return incompleteEraseResponse({
            phase: "r2_purge",
            cause: "r2_purge_threw",
            errName: err instanceof Error ? err.name : typeof err,
            deletedCount: 0,
            pagesScanned: 0,
            tombstoneExpiresAtIso: tombstone.tombstoneExpiresAtIso,
            ...(cancelledRunCount !== undefined ? { cancelledRunCount } : {}),
            ...(postgresRowsDeleted !== undefined ? { postgresRowsDeleted } : {}),
          });
        }
        if (!purge.verifiedEmpty) {
          return incompleteEraseResponse({
            phase: "r2_purge",
            cause: "r2_residual_objects",
            deletedCount: purge.deletedCount,
            pagesScanned: purge.pagesScanned,
            tombstoneExpiresAtIso: purge.tombstoneExpiresAtIso,
            ...(cancelledRunCount !== undefined ? { cancelledRunCount } : {}),
            ...(postgresRowsDeleted !== undefined ? { postgresRowsDeleted } : {}),
          });
        }
        sink.emit({
          event: "privacy_erase_completed",
          level: "info",
          surface: "privacy_api",
          extra: {
            route: routeTag,
            tenantIdHash,
            deletedCount: purge.deletedCount,
            pagesScanned: purge.pagesScanned,
            ...(cancelledRunCount !== undefined ? { cancelledRunCount } : {}),
            ...(postgresRowsDeleted !== undefined ? { postgresRowsDeleted } : {}),
          },
        });
        const okBody: PrivacyEraseResponse = {
          status: "erased",
          tenantId,
          deletedCount: purge.deletedCount,
          pagesScanned: purge.pagesScanned,
          verifiedEmpty: true,
          tombstoneInstalled: true,
          tombstoneExpiresAtIso: purge.tombstoneExpiresAtIso,
          ...(cancelledRunCount !== undefined ? { cancelledRunCount } : {}),
          ...(postgresRowsDeleted !== undefined ? { postgresRowsDeleted } : {}),
        };
        return jsonResponse(okBody, 200);
      }
      case "export-manifest": {
        const manifest = await store.exportTenantManifest(tenantId, parsedBody.exportOptions);
        sink.emit({
          event: "privacy_export_manifest_completed",
          level: "info",
          surface: "privacy_api",
          extra: {
            route: routeTag,
            tenantIdHash,
            artifactCount: manifest.artifacts.length,
            erased: manifest.erased,
            truncated: manifest.truncated,
          },
        });
        return jsonResponse(manifest, 200);
      }
      default: {
        const _exhaustive: never = privacyRoute.action;
        throw new Error(`Unhandled privacy action: ${String(_exhaustive)}`);
      }
    }
  } catch (err) {
    if (err instanceof GuardRefusalError) {
      return jsonResponse(
        {
          reason: err.reason,
          ...(err.safeExtra !== undefined ? err.safeExtra : {}),
        },
        err.statusCode,
      );
    }
    sink.emit({
      event: "privacy_internal_error",
      level: "error",
      reason: "internal_error",
      surface: "privacy_api",
      extra: { route: routeTag },
    });
    return jsonResponse({ reason: "internal_error" }, 500);
  }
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
            dispatchMode: env.dispatchMode ?? "staging_sink",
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

          // hetzner_tunnel callbacks carry hashed identity only (F1, F21): a raw tenantId or
          // projectId is a 400 there; staging_sink keeps the raw-identity envelope.
          const hashedMode = env.dispatchMode === "hetzner_tunnel";
          let cleanPayload: StageCallbackPayload;
          try {
            cleanPayload = hashedMode
              ? assertHashedCallbackPayload(parsed, "workflow", sink)
              : assertMinimalOrchestratorPayload(parsed, "workflow", sink);
          } catch (err) {
            if (err instanceof GuardRefusalError) {
              return jsonResponse({ reason: err.reason }, err.statusCode);
            }
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          if (cleanPayload.opKey !== undefined && cleanPayload.opKey !== opKey) {
            return jsonResponse({ reason: "invalid_envelope_value" }, 400);
          }

          if (hashedMode && cleanPayload.stageAttempt === undefined) {
            sink.emit({
              event: "callback_refusal",
              level: "warning",
              reason: "stale_execution_epoch",
              surface: "worker_callback",
              runId: cleanPayload.runId,
              extra: { cause: "stage_attempt_required" },
            });
            return jsonResponse({ reason: "stale_execution_epoch" }, 409);
          }

          if (env.runRepo === undefined) {
            sink.emit({
              event: "run_repo_not_configured",
              level: "error",
              reason: "run_repo_not_configured",
              surface: "worker_callback",
              runId: cleanPayload.runId,
            });
            return jsonResponse({ reason: "run_repo_not_configured" }, 503);
          }

          if (env.orchestrator === undefined) {
            sink.emit({
              event: "orchestrator_not_configured",
              level: "error",
              reason: "orchestrator_not_configured",
              surface: "worker_callback",
              runId: cleanPayload.runId,
            });
            return jsonResponse({ reason: "orchestrator_not_configured" }, 503);
          }

          const run = await env.runRepo.getRun(cleanPayload.runId);
          if (run === null) {
            // Art. 17 erased tenants have their Postgres rows deleted alongside the 30d R2 tombstone;
            // return 410 tenant_erased before 404 run_not_found so late callbacks receive the contracted status.
            if (env.artifactBucket !== undefined) {
              const store = new CloudflareR2ArtifactStore(env.artifactBucket, sink, nowMs);
              const erased =
                "tenantIdHash" in cleanPayload
                  ? await store.isTenantErasedByHash(cleanPayload.tenantIdHash)
                  : await store.isTenantErased(cleanPayload.tenantId);
              if (erased) {
                sink.emit({
                  event: "callback_refusal",
                  level: "warning",
                  reason: "tenant_erased",
                  surface: "worker_callback",
                  runId: cleanPayload.runId,
                });
                return jsonResponse({ reason: "tenant_erased" }, 410);
              }
            }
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

          // Exact executionEpoch === currentExecutionEpoch equality + full run ownership check
          // (hashed identity compared with the run's hashes in hetzner_tunnel mode, F1/F21).
          const identityMatches =
            "tenantIdHash" in cleanPayload
              ? cleanPayload.tenantIdHash === (await hashTenantId(run.tenantId)) &&
                cleanPayload.projectIdHash === (await hashProjectId(run.projectId))
              : cleanPayload.tenantId === run.tenantId && cleanPayload.projectId === run.projectId;
          if (
            cleanPayload.executionEpoch === undefined ||
            cleanPayload.executionEpoch !== run.executionEpoch ||
            String(cleanPayload.executionEpoch) !== headerEpoch ||
            !identityMatches ||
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

          // Fail-closed Art. 17 erased-tenant check BEFORE mutating CallbackInboxDO or waking the Workflow.
          if (env.artifactBucket !== undefined) {
            const store = new CloudflareR2ArtifactStore(env.artifactBucket, sink, nowMs);
            if (await store.isTenantErased(run.tenantId)) {
              sink.emit({
                event: "callback_refusal",
                level: "warning",
                reason: "tenant_erased",
                surface: "worker_callback",
                runId: run.runId,
              });
              return jsonResponse({ reason: "tenant_erased" }, 410);
            }
          }

          // The attempt joins the dedup key so an attempt's callback never dedups a later attempt's.
          const dedupKey =
            cleanPayload.stageAttempt !== undefined
              ? `${run.runId}:${opKey}:${cleanPayload.executionEpoch}:${cleanPayload.stageAttempt}`
              : `${run.runId}:${opKey}:${cleanPayload.executionEpoch}`;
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
            return handlePrivacyRequest(request, url, env, state, sink, nowMs);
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
              sink.emit({
                event: "main_guard_not_configured",
                level: "error",
                reason: "main_guard_not_configured",
                surface: "main_guard_do",
              });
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
