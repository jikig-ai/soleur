/**
 * Gate 3 Hetzner runner Cloudflare Tunnel bridge adapter seam (CTO Ruling T4).
 *
 * Supports two explicit dispatch modes without mutating Gate 2 `dispatch-sink.tf`
 * or `apps/web-platform/infra/tunnel.tf`:
 * - `staging_sink` (default): targets `dispatch-staging.soleur.ai` only; `reconciler`
 *   stays `undefined` so a stateless sink never synthesizes `not_found`. Credentials are
 *   the `FACTORY_STAGING_*` / `FACTORY_DISPATCH_HMAC_SECRET` values, passed through
 *   byte-identical.
 * - `hetzner_tunnel`: targets `factory-runner-staging.soleur.ai` ONLY and attaches an
 *   HMAC + CF Access signed `ExternalReconcilePort` (`POST <origin>/v1/reconcile`).
 *   Credentials are the dedicated `FACTORY_RUNNER_*` values, used verbatim and refused
 *   (`runner_credentials_not_configured` / `runner_credentials_reused`) when missing,
 *   padded, shorter than 32 UTF-8 bytes, or equal to any other Worker secret.
 *
 * `factory-runner.soleur.ai` (production runner) is refused with
 * `production_tunnel_forbidden` in every mode via `RUNNER_PRODUCTION_HOSTS`.
 * `resolveRunnerBridgeConfig()` is the single chokepoint choosing mode, URLs and
 * credentials; URLs are validated before credentials are resolved.
 */

import {
  ALLOWED_STAGING_HOST,
  GuardRefusalError,
  PRODUCTION_FORBIDDEN_HOSTS,
  RAW_DOT_SEGMENT_RE,
  UTF8_ENCODER,
  isRecord,
  readBoundedResponseText,
} from "./contracts.ts";
import type { CfRuntimeEnv } from "./cf-runtime.ts";
import { createCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import type {
  ExternalReconcilePort,
  ExternalReconcileResult,
  TunnelFetcher,
} from "./workflow.ts";

export const STAGING_SINK_HOST = ALLOWED_STAGING_HOST;
export { PRODUCTION_FORBIDDEN_HOSTS };

/**
 * Production runner hosts refused in every dispatch mode (Guard 2). Only the
 * production-authorization PR (after #14326/#14327 and Gate 3 PASSED) may remove an
 * entry from this set; no staging change may.
 */
export const RUNNER_PRODUCTION_HOSTS: ReadonlySet<string> = new Set(["factory-runner.soleur.ai"]);

const HETZNER_TUNNEL_HOST_RE = /^factory-runner-staging\.soleur\.ai$/;
const MIN_RUNNER_CREDENTIAL_BYTES = 32;

/**
 * The three dedicated runner credential bindings read in `hetzner_tunnel` mode: the single
 * source of truth for runner credential names (resolver, env type, and worker.tf drift test).
 */
export const RUNNER_CREDENTIAL_BINDINGS = [
  "FACTORY_RUNNER_ACCESS_CLIENT_ID",
  "FACTORY_RUNNER_ACCESS_CLIENT_SECRET",
  "FACTORY_RUNNER_DISPATCH_HMAC_SECRET",
] as const;
type RunnerCredentialBinding = (typeof RUNNER_CREDENTIAL_BINDINGS)[number];

/**
 * Every non-runner Worker secret a runner credential must never equal (CTO R2-2 / S1).
 * With `RUNNER_CREDENTIAL_BINDINGS` it classifies every `type = "secret_text"` binding in
 * `apps/factory-orchestrator/infra/worker.tf` (pinned by a drift test).
 */
export const RUNNER_CREDENTIAL_REUSE_BINDINGS = [
  "FACTORY_STAGING_ACCESS_CLIENT_ID",
  "FACTORY_STAGING_ACCESS_CLIENT_SECRET",
  "FACTORY_DISPATCH_HMAC_SECRET",
  "CALLBACK_HMAC_SECRET",
  "MAIN_GUARD_INTERNAL_SECRET",
  "REPAIR_ATTESTATION_SECRET",
  "PRIVACY_HMAC_SECRET",
  "FACTORY_SUPABASE_SERVICE_ROLE_KEY",
] as const;
const DEFAULT_RECONCILE_TIMEOUT_MS = 10_000;
const MAX_RECONCILE_RESPONSE_BYTES = 64 * 1024;

/** Credentials for every Worker -> runner request (dispatch and reconcile). */
export interface RunnerCredentials {
  readonly accessClientId: string;
  readonly accessClientSecret: string;
  readonly hmacSecret: string;
}

export type RunnerBridgeConfig =
  | {
      readonly mode: "staging_sink";
      readonly dispatchUrl: string;
      readonly credentials: RunnerCredentials;
    }
  | {
      readonly mode: "hetzner_tunnel";
      readonly dispatchUrl: string;
      readonly reconcileUrl: string;
      readonly credentials: RunnerCredentials;
    };

/** The bridge never takes the whole `CfRuntimeEnv`: only these bindings. */
export type RunnerBridgeEnvLike = Pick<
  CfRuntimeEnv,
  | "FACTORY_DISPATCH_MODE"
  | "FACTORY_STAGING_DISPATCH_URL"
  | "FACTORY_RUNNER_TUNNEL_URL"
  | "FACTORY_RUNNER_RECONCILE_URL"
  | RunnerCredentialBinding
  | (typeof RUNNER_CREDENTIAL_REUSE_BINDINGS)[number]
>;

function assertRunnerEndpointAllowed(
  rawUrl: string | undefined,
  mode: RunnerBridgeConfig["mode"],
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
  if (RUNNER_PRODUCTION_HOSTS.has(normalizedHost)) {
    throw new GuardRefusalError(
      "production_tunnel_forbidden",
      403,
      "Refusing production runner host; Gate 3 permits factory-runner-staging.soleur.ai only",
    );
  }

  switch (mode) {
    case "staging_sink":
      if (normalizedHost !== STAGING_SINK_HOST) {
        throw new GuardRefusalError(
          "host_not_in_staging_allowlist",
          403,
          "staging_sink mode permits dispatch-staging.soleur.ai only",
        );
      }
      break;
    case "hetzner_tunnel":
      if (!HETZNER_TUNNEL_HOST_RE.test(normalizedHost)) {
        throw new GuardRefusalError(
          "host_not_in_staging_allowlist",
          403,
          "hetzner_tunnel mode permits factory-runner-staging.soleur.ai only",
        );
      }
      break;
    default: {
      const _exhaustive: never = mode;
      throw new GuardRefusalError(
        "invalid_dispatch_mode",
        400,
        `Unsupported dispatch mode: ${String(_exhaustive)}`,
      );
    }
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

function requireRunnerCredential(
  env: RunnerBridgeEnvLike,
  variable: RunnerCredentialBinding,
): string {
  const value: unknown = env[variable];
  // Messages name the variable and the cause only, never the value.
  const refuse = (cause: string): GuardRefusalError =>
    new GuardRefusalError("runner_credentials_not_configured", 503, `${variable} ${cause}`, {
      variable,
    });
  if (typeof value !== "string" || value.length === 0) {
    throw refuse("is not set");
  }
  if (value !== value.trim()) {
    throw refuse("has leading or trailing whitespace");
  }
  if (UTF8_ENCODER.encode(value).byteLength < MIN_RUNNER_CREDENTIAL_BYTES) {
    throw refuse(`is shorter than ${MIN_RUNNER_CREDENTIAL_BYTES} bytes`);
  }
  return value;
}

/**
 * Resolves the dedicated runner credentials (`hetzner_tunnel` only). Each value must be
 * a non-empty string equal to its own `.trim()` and at least 32 UTF-8 bytes; then no
 * runner value may equal (exactly or after trimming either side) any other runner value or
 * any bound non-runner Worker secret.
 * Refusals name variables only, never values or prefixes. No staging fallback.
 */
function resolveRunnerCredentials(env: RunnerBridgeEnvLike): RunnerCredentials {
  const credentials: RunnerCredentials = {
    accessClientId: requireRunnerCredential(env, "FACTORY_RUNNER_ACCESS_CLIENT_ID"),
    accessClientSecret: requireRunnerCredential(env, "FACTORY_RUNNER_ACCESS_CLIENT_SECRET"),
    hmacSecret: requireRunnerCredential(env, "FACTORY_RUNNER_DISPATCH_HMAC_SECRET"),
  };
  const runnerMembers: ReadonlyArray<{ readonly name: RunnerCredentialBinding; readonly value: string }> = [
    { name: "FACTORY_RUNNER_ACCESS_CLIENT_ID", value: credentials.accessClientId },
    { name: "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", value: credentials.accessClientSecret },
    { name: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET", value: credentials.hmacSecret },
  ];
  const membershipSet: ReadonlyArray<{ readonly name: string; readonly value: unknown }> = [
    ...runnerMembers,
    ...RUNNER_CREDENTIAL_REUSE_BINDINGS.map((name) => ({ name, value: env[name] })),
  ];
  for (const runner of runnerMembers) {
    for (const other of membershipSet) {
      if (other.name === runner.name) continue;
      // Unbound or empty entries are skipped, never a collision.
      if (typeof other.value !== "string" || other.value.length === 0) continue;
      // Trimmed compare (SEC-1): a whitespace-padded copy is still reuse. Runner values are
      // already equal to their own `.trim()` (requireRunnerCredential), so trimming `other`
      // covers the exact compare too. The trim is compare-only; nothing sent is trimmed.
      if (other.value.trim() === runner.value) {
        throw new GuardRefusalError(
          "runner_credentials_reused",
          503,
          `${runner.name} must not reuse the value of ${other.name}`,
          { collidingVarA: runner.name, collidingVarB: other.name },
        );
      }
    }
  }
  return credentials;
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
      // Byte-identical pass-through: no trim, no presence or reuse check, and
      // FACTORY_RUNNER_* is never read in this mode.
      return {
        mode: "staging_sink",
        dispatchUrl,
        credentials: {
          accessClientId: env.FACTORY_STAGING_ACCESS_CLIENT_ID,
          accessClientSecret: env.FACTORY_STAGING_ACCESS_CLIENT_SECRET,
          hmacSecret: env.FACTORY_DISPATCH_HMAC_SECRET,
        },
      };
    }
    case "hetzner_tunnel": {
      const dispatchUrl = assertRunnerEndpointAllowed(
        env.FACTORY_RUNNER_TUNNEL_URL,
        "hetzner_tunnel",
        "/v1/dispatch",
      );
      const dispatchOrigin = new URL(dispatchUrl).origin;
      const rawReconcile =
        env.FACTORY_RUNNER_RECONCILE_URL !== undefined &&
        env.FACTORY_RUNNER_RECONCILE_URL.trim().length > 0
          ? env.FACTORY_RUNNER_RECONCILE_URL
          : `${dispatchOrigin}/v1/reconcile`;
      const reconcileUrl = assertRunnerEndpointAllowed(
        rawReconcile,
        "hetzner_tunnel",
        "/v1/reconcile",
      );
      if (new URL(reconcileUrl).origin !== dispatchOrigin) {
        throw new GuardRefusalError(
          "host_not_in_staging_allowlist",
          403,
          "Reconcile origin must match dispatch origin",
        );
      }
      // Credentials are resolved only after both URLs pass, so every URL refusal keeps its own reason.
      const credentials = resolveRunnerCredentials(env);
      return { mode: "hetzner_tunnel", dispatchUrl, reconcileUrl, credentials };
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
}

export function createRunnerTunnelBridge(deps: {
  readonly config: RunnerBridgeConfig;
  readonly fetcher: TunnelFetcher;
  readonly nowMs?: () => number;
  readonly reconcileTimeoutMs?: number;
}): RunnerTunnelBridge {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const reconcileTimeoutMs = deps.reconcileTimeoutMs ?? DEFAULT_RECONCILE_TIMEOUT_MS;

  let reconciler: ExternalReconcilePort | undefined;
  if (deps.config.mode === "hetzner_tunnel") {
    const reconcileUrl = deps.config.reconcileUrl;
    const credentials = deps.config.credentials;
    const reconcilePath = new URL(reconcileUrl).pathname;
    reconciler = {
      async reconcileByOpKey(params): Promise<ExternalReconcileResult> {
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
          secret: credentials.hmacSecret,
          direction: "worker-to-runner",
          method: "POST",
          path: reconcilePath,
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
              "cf-access-client-id": credentials.accessClientId,
              "cf-access-client-secret": credentials.accessClientSecret,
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
          await res.body?.cancel().catch(() => undefined);
          return { kind: "probe_error", reason: `reconcile_http_${res.status}` };
        }

        const bodyRead = await readBoundedResponseText(res, MAX_RECONCILE_RESPONSE_BYTES);
        if (!bodyRead.ok) {
          return {
            kind: "probe_error",
            reason:
              bodyRead.reason === "response_too_large"
                ? "reconcile_response_too_large"
                : "reconcile_body_read_error",
          };
        }
        const rawText = bodyRead.text;

        let parsed: unknown;
        try {
          parsed = JSON.parse(rawText) as unknown;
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
    };
  }

  return {
    mode: deps.config.mode,
    dispatchUrl: deps.config.dispatchUrl,
    reconciler,
  };
}
