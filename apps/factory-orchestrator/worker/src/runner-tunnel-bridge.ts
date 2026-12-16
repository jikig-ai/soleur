/**
 * Gate 3 Hetzner runner Cloudflare Tunnel bridge adapter seam (CTO Ruling T4).
 *
 * Supports two explicit dispatch modes without mutating Gate 2 `dispatch-sink.tf`
 * or `apps/web-platform/infra/tunnel.tf`:
 * - `staging_sink` (default): targets `dispatch-staging.soleur.ai` only; `reconciler`
 *   stays `undefined` so a stateless sink never synthesizes `not_found`.
 * - `hetzner_tunnel`: targets `^factory-runner(-staging)?\.soleur\.ai$` and attaches
 *   an HMAC + CF Access signed `ExternalReconcilePort` (`POST <origin>/v1/reconcile`).
 */

import {
  GuardRefusalError,
  UTF8_ENCODER,
  isRecord,
  type MinimalOrchestratorEnvelope,
  type TelemetrySink,
} from "./contracts.ts";
import {
  createCanonicalHmacHeader,
  dispatchStageOverTunnel,
  type DispatchOutcome,
  type ExternalReconcilePort,
  type ExternalReconcileResult,
  type TunnelFetcher,
} from "./workflow.ts";

export const STAGING_SINK_HOST = "dispatch-staging.soleur.ai";
const HETZNER_TUNNEL_HOST_RE = /^factory-runner(?:-staging)?\.soleur\.ai$/;
const PRODUCTION_FORBIDDEN_HOSTS: ReadonlySet<string> = new Set([
  "deploy.soleur.ai",
  "ssh.soleur.ai",
  "registry.soleur.ai",
  "app.soleur.ai",
  "deploy-bridge.soleur.ai",
]);

const PRIVATE_OR_METADATA_HOST_RE =
  /^(?:localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(?:1[6-9]|2\d|3[01])\.|0\.0\.0\.0|\[?::1\]?|\[?fe80:|\[?fc|\[?fd)/i;
const RAW_DOT_SEGMENT_RE = /(?:^|[\\/])(?:\.|%2e){1,2}(?:[\\/]|$)/i;

const DEFAULT_RECONCILE_TIMEOUT_MS = 10_000;

export type RunnerBridgeConfig =
  | {
      readonly mode: "staging_sink";
      readonly dispatchUrl: string;
    }
  | {
      readonly mode: "hetzner_tunnel";
      readonly dispatchUrl: string;
      readonly reconcileUrl: string;
    };

export interface RunnerBridgeEnvLike {
  readonly FACTORY_DISPATCH_MODE?: string;
  readonly FACTORY_STAGING_DISPATCH_URL?: string;
  readonly FACTORY_RUNNER_TUNNEL_URL?: string;
  readonly FACTORY_RUNNER_RECONCILE_URL?: string;
}

function assertRunnerEndpointAllowed(
  rawUrl: string | undefined,
  mode: "staging_sink" | "hetzner_tunnel",
  expectedPath: "/v1/dispatch" | "/v1/reconcile",
): string {
  if (rawUrl === undefined || rawUrl.trim().length === 0) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      400,
      `Runner endpoint URL is required for mode=${mode}`,
    );
  }
  if (rawUrl.includes("?") || rawUrl.includes("#") || RAW_DOT_SEGMENT_RE.test(rawUrl)) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      400,
      "Runner endpoint URL must not contain query, fragment, or dot-segments",
    );
  }

  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      400,
      "Invalid runner endpoint URL",
    );
  }

  if (parsed.protocol !== "https:") {
    throw new GuardRefusalError(
      "https_required",
      400,
      "Runner endpoint URL must use https://",
      { protocol: parsed.protocol },
    );
  }

  if (
    parsed.username !== "" ||
    parsed.password !== "" ||
    (parsed.port !== "" && parsed.port !== "443")
  ) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "Refusing embedded credentials or non-443 port in runner endpoint URL",
    );
  }

  const normalizedHost = parsed.hostname.toLowerCase().replace(/\.+$/, "");
  if (PRODUCTION_FORBIDDEN_HOSTS.has(normalizedHost)) {
    throw new GuardRefusalError(
      "production_tunnel_forbidden",
      403,
      "Refusing production Soleur host in runner tunnel bridge",
    );
  }
  if (PRIVATE_OR_METADATA_HOST_RE.test(normalizedHost)) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "Refusing loopback, private, or metadata host in runner tunnel bridge",
    );
  }

  if (mode === "staging_sink") {
    if (normalizedHost !== STAGING_SINK_HOST) {
      throw new GuardRefusalError(
        "host_not_in_staging_allowlist",
        403,
        "staging_sink mode permits dispatch-staging.soleur.ai only",
      );
    }
  } else if (!HETZNER_TUNNEL_HOST_RE.test(normalizedHost)) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "hetzner_tunnel mode permits factory-runner(-staging).soleur.ai only",
    );
  }

  if (parsed.pathname !== expectedPath) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      `Runner endpoint path must equal ${expectedPath}`,
    );
  }

  return `https://${normalizedHost}${expectedPath}`;
}

export function resolveRunnerBridgeConfig(env: RunnerBridgeEnvLike): RunnerBridgeConfig {
  const rawMode = env.FACTORY_DISPATCH_MODE?.trim();
  const mode = rawMode === undefined || rawMode.length === 0 ? "staging_sink" : rawMode;

  switch (mode) {
    case "staging_sink": {
      const dispatchUrl = assertRunnerEndpointAllowed(
        env.FACTORY_STAGING_DISPATCH_URL,
        "staging_sink",
        "/v1/dispatch",
      );
      return { mode: "staging_sink", dispatchUrl };
    }
    case "hetzner_tunnel": {
      const dispatchUrl = assertRunnerEndpointAllowed(
        env.FACTORY_RUNNER_TUNNEL_URL,
        "hetzner_tunnel",
        "/v1/dispatch",
      );
      const rawReconcile =
        env.FACTORY_RUNNER_RECONCILE_URL !== undefined &&
        env.FACTORY_RUNNER_RECONCILE_URL.trim().length > 0
          ? env.FACTORY_RUNNER_RECONCILE_URL
          : `${new URL(dispatchUrl).origin}/v1/reconcile`;
      const reconcileUrl = assertRunnerEndpointAllowed(
        rawReconcile,
        "hetzner_tunnel",
        "/v1/reconcile",
      );
      return { mode: "hetzner_tunnel", dispatchUrl, reconcileUrl };
    }
    default:
      throw new GuardRefusalError(
        "invalid_dispatch_mode",
        400,
        "FACTORY_DISPATCH_MODE must be staging_sink or hetzner_tunnel",
      );
  }
}

export interface RunnerTunnelBridge {
  readonly mode: RunnerBridgeConfig["mode"];
  readonly dispatchUrl: string;
  readonly reconciler: ExternalReconcilePort | undefined;
  dispatchStage(input: {
    readonly payload: MinimalOrchestratorEnvelope;
    readonly nonce?: string;
    readonly timeoutMs?: number;
  }): Promise<DispatchOutcome>;
}

export function createRunnerTunnelBridge(deps: {
  readonly config: RunnerBridgeConfig;
  readonly accessClientId: string;
  readonly accessClientSecret: string;
  readonly hmacSecret: string;
  readonly fetcher: TunnelFetcher;
  readonly telemetry?: TelemetrySink;
  readonly nowMs?: () => number;
  readonly reconcileTimeoutMs?: number;
}): RunnerTunnelBridge {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const reconcileTimeoutMs = deps.reconcileTimeoutMs ?? DEFAULT_RECONCILE_TIMEOUT_MS;

  const reconciler: ExternalReconcilePort | undefined =
    deps.config.mode === "hetzner_tunnel"
      ? {
          async reconcileByOpKey(params): Promise<ExternalReconcileResult> {
            const reconcileUrl =
              deps.config.mode === "hetzner_tunnel" ? deps.config.reconcileUrl : "";
            const url = new URL(reconcileUrl);
            const timestampSec = String(Math.floor(nowMs() / 1000));
            const nonce = crypto.randomUUID();
            const bodyText = JSON.stringify({
              runId: params.runId,
              tenantId: params.tenantId,
              projectId: params.projectId,
              repoId: params.repoId,
              stage: params.stage,
              stageAttempt: params.stageAttempt,
              executionEpoch: params.executionEpoch,
              opKey: params.opKey,
            });
            const bodyBytes = UTF8_ENCODER.encode(bodyText);
            const signature = await createCanonicalHmacHeader({
              secret: deps.hmacSecret,
              direction: "worker-to-runner",
              method: "POST",
              path: url.pathname,
              timestampSec,
              nonce,
              opKey: params.opKey,
              executionEpoch: String(params.executionEpoch),
              bodyBytes,
            });

            let res: Response;
            try {
              res = await deps.fetcher.fetch(reconcileUrl, {
                method: "POST",
                redirect: "error",
                signal: AbortSignal.timeout(reconcileTimeoutMs),
                headers: {
                  "content-type": "application/json",
                  "cf-access-client-id": deps.accessClientId,
                  "cf-access-client-secret": deps.accessClientSecret,
                  "soleur-op-key": params.opKey,
                  "x-soleur-timestamp": timestampSec,
                  "x-soleur-nonce": nonce,
                  "x-soleur-execution-epoch": String(params.executionEpoch),
                  "x-soleur-signature": signature,
                },
                body: bodyText,
              });
            } catch (err) {
              return {
                kind: "probe_error",
                reason: err instanceof Error ? err.name : "reconcile_transport_error",
              };
            }

            if (res.status !== 200) {
              return { kind: "probe_error", reason: `reconcile_http_${res.status}` };
            }

            let parsed: unknown;
            try {
              parsed = await res.json();
            } catch {
              return { kind: "probe_error", reason: "reconcile_invalid_json" };
            }
            if (!isRecord(parsed)) {
              return { kind: "probe_error", reason: "reconcile_malformed_body" };
            }

            const kind = parsed["kind"];
            const opKey = parsed["opKey"];
            if (typeof opKey !== "string" || opKey !== params.opKey) {
              return { kind: "probe_error", reason: "reconcile_op_key_mismatch" };
            }

            switch (kind) {
              case "found_running":
                return { kind: "found_running", opKey };
              case "not_found":
                return { kind: "not_found", opKey };
              case "found_completed": {
                const outcome = parsed["outcome"];
                const headSha = parsed["headSha"];
                if (outcome !== "succeeded" && outcome !== "failed") {
                  return { kind: "probe_error", reason: "reconcile_invalid_outcome" };
                }
                return {
                  kind: "found_completed",
                  opKey,
                  outcome,
                  ...(typeof headSha === "string" && headSha.length > 0 ? { headSha } : {}),
                };
              }
              default:
                return { kind: "probe_error", reason: "reconcile_unknown_kind" };
            }
          },
        }
      : undefined;

  return {
    mode: deps.config.mode,
    dispatchUrl: deps.config.dispatchUrl,
    reconciler,
    dispatchStage: (input) =>
      dispatchStageOverTunnel({
        fetcher: deps.fetcher,
        dispatchUrl: deps.config.dispatchUrl,
        accessClientId: deps.accessClientId,
        accessClientSecret: deps.accessClientSecret,
        hmacSecret: deps.hmacSecret,
        nonce: input.nonce ?? crypto.randomUUID(),
        nowMs: nowMs(),
        ...(input.timeoutMs !== undefined ? { timeoutMs: input.timeoutMs } : {}),
        payload: input.payload,
        ...(deps.telemetry !== undefined ? { telemetry: deps.telemetry } : {}),
      }),
  };
}
