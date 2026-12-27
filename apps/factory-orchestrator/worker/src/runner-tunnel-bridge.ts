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
 * Every runner answer the ADR-352 wire table marks signed is verified over its raw bytes
 * against this request (T5) before it is parsed; reconcile replies are bound per F2, and the
 * purge client (`createRunnerPurgeClient`) counts only a verified signed 200 as acknowledgement.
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
  readBoundedResponseBytes,
  readBoundedResponseText,
} from "./contracts.ts";
import type { CfRuntimeEnv } from "./cf-runtime.ts";
import {
  createCanonicalHmacHeader,
  tenantIdHash as hashTenantId,
  verifyCanonicalHmacResponse,
} from "../../contract/canonical-hmac.ts";
import {
  PURGE_CLIENT_TIMEOUT_MS,
  PURGE_EXECUTION_EPOCH,
  RUNNER_RESPONSE_BODY_CAP_BYTES,
  WIRE_HEADERS,
  isSignedResponse,
  isSha256Hex,
  parsePurgeReply,
  parseReconcileReply,
  parseRunnerResponse,
  purgeOpKey,
  type RunnerResponse,
  type RunnerRoute,
} from "../../contract/runner-wire.ts";
import type {
  DispatchMode,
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
  | "FACTORY_RUNNER_PURGE_URL"
  | RunnerCredentialBinding
  | (typeof RUNNER_CREDENTIAL_REUSE_BINDINGS)[number]
>;

function assertRunnerEndpointAllowed(
  rawUrl: string | undefined,
  mode: RunnerBridgeConfig["mode"],
  expectedPath: "/v1/dispatch" | "/v1/reconcile" | "/v1/purge",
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

/**
 * The resolved dispatch mode name for `/health` (`dispatchMode`) and the Worker env: the raw
 * `FACTORY_DISPATCH_MODE` (empty means `staging_sink`), or `unresolved` for any other value.
 * It reads no URL or credential, so `/health` never throws on a misconfigured runner binding.
 */
export function resolveDispatchModeName(
  env: Pick<RunnerBridgeEnvLike, "FACTORY_DISPATCH_MODE">,
): DispatchMode | "unresolved" {
  const rawMode = env.FACTORY_DISPATCH_MODE?.trim();
  if (rawMode === undefined || rawMode.length === 0 || rawMode === "staging_sink") return "staging_sink";
  if (rawMode === "hetzner_tunnel") return "hetzner_tunnel";
  return "unresolved";
}

/** The runner purge endpoint and credentials (ADR-352 D9, F6). */
export interface RunnerPurgeConfig {
  readonly purgeUrl: string;
  readonly credentials: RunnerCredentials;
}

/**
 * Resolves the runner purge config whatever the dispatch mode (F6): `null` when neither
 * `FACTORY_RUNNER_TUNNEL_URL` nor `FACTORY_RUNNER_PURGE_URL` is bound (no runner exists, the
 * erase handler schedules nothing). Otherwise the purge URL (`FACTORY_RUNNER_PURGE_URL`, or
 * `/v1/purge` on the tunnel origin) passes the same host allowlist as dispatch, must share the
 * dispatch origin when both are bound, and the runner credentials are resolved with the same
 * presence and reuse rules. Throws `GuardRefusalError` on a misconfigured binding.
 */
export function resolveRunnerPurgeConfig(env: RunnerBridgeEnvLike): RunnerPurgeConfig | null {
  const tunnel = env.FACTORY_RUNNER_TUNNEL_URL?.trim() ?? "";
  const override = env.FACTORY_RUNNER_PURGE_URL?.trim() ?? "";
  if (tunnel.length === 0 && override.length === 0) {
    return null;
  }
  let dispatchOrigin: string | null = null;
  if (tunnel.length > 0) {
    dispatchOrigin = new URL(
      assertRunnerEndpointAllowed(env.FACTORY_RUNNER_TUNNEL_URL, "hetzner_tunnel", "/v1/dispatch"),
    ).origin;
  }
  const rawPurge = override.length > 0 ? env.FACTORY_RUNNER_PURGE_URL : `${dispatchOrigin ?? ""}/v1/purge`;
  const purgeUrl = assertRunnerEndpointAllowed(rawPurge, "hetzner_tunnel", "/v1/purge");
  if (dispatchOrigin !== null && new URL(purgeUrl).origin !== dispatchOrigin) {
    throw new GuardRefusalError(
      "host_not_in_staging_allowlist",
      403,
      "Purge origin must match dispatch origin",
    );
  }
  return { purgeUrl, credentials: resolveRunnerCredentials(env) };
}

/** Result of {@link readVerifiedRunnerResponse}. */
export type VerifiedRunnerResponse =
  | { readonly ok: true; readonly response: RunnerResponse }
  | { readonly ok: false; readonly failure: "signature"; readonly reason: string }
  | { readonly ok: false; readonly failure: "parse"; readonly reason: string };

/**
 * Reads a runner answer whose status the wire table marks signed, verifies the signature over
 * the raw bytes against this request (T5), binds `body.status` and `body.opKey`, and checks the
 * `(route, status, code)` row is signed. A missing or invalid signature, an unreadable body or
 * a body not bound to this request is `failure: "signature"`; a verified body outside the
 * table is `failure: "parse"`.
 */
export async function readVerifiedRunnerResponse(input: {
  readonly res: Response;
  readonly route: RunnerRoute;
  readonly hmacSecret: string;
  readonly path: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly nowMs: number;
}): Promise<VerifiedRunnerResponse> {
  const status = input.res.status;
  const read = await readBoundedResponseBytes(input.res, RUNNER_RESPONSE_BODY_CAP_BYTES);
  if (!read.ok) {
    return { ok: false, failure: "signature", reason: read.reason };
  }
  const verified = await verifyCanonicalHmacResponse({
    secret: input.hmacSecret,
    request: {
      method: "POST",
      path: input.path,
      nonce: input.nonce,
      opKey: input.opKey,
      executionEpoch: input.executionEpoch,
    },
    status,
    timestampSec: input.res.headers.get(WIRE_HEADERS.timestamp),
    signatureHex: input.res.headers.get(WIRE_HEADERS.signature),
    bodyBytes: read.bytes,
    nowMs: input.nowMs,
  });
  if (!verified.ok) {
    return { ok: false, failure: "signature", reason: verified.reason };
  }
  const parsed = parseRunnerResponse(read.bytes, { status, opKey: input.opKey });
  if (!parsed.ok) {
    return { ok: false, failure: "parse", reason: parsed.code };
  }
  if (!isSignedResponse(input.route, status, parsed.value.code)) {
    return { ok: false, failure: "parse", reason: "not_in_wire_table" };
  }
  return { ok: true, response: parsed.value };
}

/** Reads an unsigned runner 503 body's `code` (exact compare; "" when absent or unreadable). */
async function readUnsigned503Code(res: Response): Promise<string> {
  const bodyRead = await readBoundedResponseText(res, RUNNER_RESPONSE_BODY_CAP_BYTES);
  if (!bodyRead.ok) return "";
  try {
    const parsed: unknown = JSON.parse(bodyRead.text);
    return isRecord(parsed) && typeof parsed["code"] === "string" ? parsed["code"] : "";
  } catch {
    return "";
  }
}

/**
 * Builds the signed Worker -> runner request headers shared by reconcile, purge and the
 * `live-runner-dr-drill.ts` probes: CF Access service token, 9-field `worker-to-runner` HMAC,
 * and the bound `soleur-op-key` / `x-soleur-execution-epoch` headers.
 */
export async function signedRunnerHeaders(input: {
  readonly credentials: RunnerCredentials;
  readonly path: string;
  readonly nonce: string;
  readonly timestampSec: string;
  readonly opKey: string;
  readonly executionEpoch: string;
  readonly bodyBytes: Uint8Array;
}): Promise<Record<string, string>> {
  const signature = await createCanonicalHmacHeader({
    secret: input.credentials.hmacSecret,
    direction: "worker-to-runner",
    method: "POST",
    path: input.path,
    timestampSec: input.timestampSec,
    nonce: input.nonce,
    opKey: input.opKey,
    executionEpoch: input.executionEpoch,
    bodyBytes: input.bodyBytes,
  });
  return {
    "content-type": "application/json",
    "cf-access-client-id": input.credentials.accessClientId,
    "cf-access-client-secret": input.credentials.accessClientSecret,
    [WIRE_HEADERS.opKey]: input.opKey,
    [WIRE_HEADERS.timestamp]: input.timestampSec,
    [WIRE_HEADERS.nonce]: input.nonce,
    [WIRE_HEADERS.executionEpoch]: input.executionEpoch,
    [WIRE_HEADERS.signature]: signature,
  };
}

/** Result of one runner purge call. */
export type RunnerPurgeCallResult =
  | { readonly kind: "acknowledged"; readonly erasedOps: number; readonly workspacesDeleted: number }
  | { readonly kind: "unacknowledged"; readonly reason: string };

/** Signed `/v1/purge` client: a verified, parsed signed 200 is the only acknowledgement (D9). */
export interface RunnerPurgeClient {
  purge(tenantIdHash: string): Promise<RunnerPurgeCallResult>;
}

/**
 * Creates the purge client. The canonical input uses opKey `purge:<tenantIdHash>` and epoch
 * `"0"`; the body is exactly `{ tenantIdHash }`, so no raw tenant id reaches the runner. The
 * call never throws: transport errors and every non-acknowledging answer are `unacknowledged`.
 */
export function createRunnerPurgeClient(deps: {
  readonly config: RunnerPurgeConfig;
  readonly fetcher: TunnelFetcher;
  readonly nowMs?: () => number;
  readonly timeoutMs?: number;
}): RunnerPurgeClient {
  const nowMs = deps.nowMs ?? (() => Date.now());
  const timeoutMs = deps.timeoutMs ?? PURGE_CLIENT_TIMEOUT_MS;
  const purgePath = new URL(deps.config.purgeUrl).pathname;
  return {
    async purge(tenantIdHash: string): Promise<RunnerPurgeCallResult> {
      if (!isSha256Hex(tenantIdHash)) {
        return { kind: "unacknowledged", reason: "invalid_tenant_id_hash" };
      }
      const opKey = purgeOpKey(tenantIdHash);
      const nonce = crypto.randomUUID();
      const bodyText = JSON.stringify({ tenantIdHash });
      const headers = await signedRunnerHeaders({
        credentials: deps.config.credentials,
        path: purgePath,
        nonce,
        timestampSec: String(Math.floor(nowMs() / 1000)),
        opKey,
        executionEpoch: PURGE_EXECUTION_EPOCH,
        bodyBytes: UTF8_ENCODER.encode(bodyText),
      });
      let res: Response;
      try {
        res = await deps.fetcher.fetch(deps.config.purgeUrl, {
          method: "POST",
          redirect: "error",
          signal: AbortSignal.timeout(timeoutMs),
          headers,
          body: bodyText,
        });
      } catch (err) {
        return { kind: "unacknowledged", reason: err instanceof Error ? err.name : "purge_transport_error" };
      }
      if (res.status !== 200) {
        await res.body?.cancel().catch(() => undefined);
        return { kind: "unacknowledged", reason: `purge_http_${res.status}` };
      }
      const verified = await readVerifiedRunnerResponse({
        res,
        route: "purge",
        hmacSecret: deps.config.credentials.hmacSecret,
        path: purgePath,
        nonce,
        opKey,
        executionEpoch: PURGE_EXECUTION_EPOCH,
        nowMs: nowMs(),
      });
      if (!verified.ok) {
        return {
          kind: "unacknowledged",
          reason: verified.failure === "signature" ? "purge_response_signature_invalid" : `purge_${verified.reason}`,
        };
      }
      const reply = parsePurgeReply(verified.response.body, { tenantIdHash });
      if (!reply.ok) {
        return { kind: "unacknowledged", reason: `purge_${reply.code}` };
      }
      return {
        kind: "acknowledged",
        erasedOps: reply.value.erasedOps,
        workspacesDeleted: reply.value.workspacesDeleted,
      };
    },
  };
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
        const nonce = crypto.randomUUID();
        const executionEpoch = String(params.executionEpoch);
        // T8 / F1: the tenant travels as its hash; projectId and repoId are not sent.
        const bodyText = JSON.stringify({
          runId: params.runId,
          tenantIdHash: await hashTenantId(params.tenantId),
          stage: params.stage,
          stageAttempt: params.stageAttempt,
          executionEpoch: params.executionEpoch,
          opKey: params.opKey,
        });
        const headers = await signedRunnerHeaders({
          credentials,
          path: reconcilePath,
          nonce,
          timestampSec: String(Math.floor(nowMs() / 1000)),
          opKey: params.opKey,
          executionEpoch,
          bodyBytes: UTF8_ENCODER.encode(bodyText),
        });

        let res: Response;
        try {
          res = await deps.fetcher.fetch(reconcileUrl, {
            method: "POST",
            redirect: "error",
            signal: AbortSignal.timeout(reconcileTimeoutMs),
            headers,
            body: bodyText,
          });
        } catch (err) {
          return {
            kind: "probe_error",
            reason: err instanceof Error ? err.name : "reconcile_transport_error",
          };
        }

        if (res.status === 503) {
          // F3: unsigned store refusals are retried by the Workflow's step loop.
          const code = await readUnsigned503Code(res);
          if (code === "nonce_store_fresh" || code === "state_store_unavailable") {
            return { kind: "store_unavailable", code };
          }
          return { kind: "probe_error", reason: "reconcile_http_503" };
        }
        if (res.status !== 200 && res.status !== 410) {
          await res.body?.cancel().catch(() => undefined);
          return { kind: "probe_error", reason: `reconcile_http_${res.status}` };
        }

        const verified = await readVerifiedRunnerResponse({
          res,
          route: "reconcile",
          hmacSecret: credentials.hmacSecret,
          path: reconcilePath,
          nonce,
          opKey: params.opKey,
          executionEpoch,
          nowMs: nowMs(),
        });
        if (!verified.ok) {
          if (verified.failure === "signature") {
            return { kind: "probe_error", reason: "reconcile_response_signature_invalid" };
          }
          return { kind: "probe_error", reason: verified.reason === "op_key_mismatch" ? "reconcile_op_key_mismatch" : `reconcile_${verified.reason}` };
        }
        if (verified.response.status === 410) {
          // isSignedResponse admitted only `tenant_erased` for a reconcile 410.
          return { kind: "runner_claimed_tenant_erased", opKey: params.opKey };
        }
        const reply = parseReconcileReply(verified.response.body, {
          opKey: params.opKey,
          runId: params.runId,
          executionEpoch: params.executionEpoch,
          stageAttempt: params.stageAttempt,
        });
        if (!reply.ok) {
          return {
            kind: "probe_error",
            reason: reply.code === "op_key_mismatch" ? "reconcile_op_key_mismatch" : `reconcile_${reply.code}`,
          };
        }
        const value = reply.value;
        switch (value.kind) {
          case "not_found":
            return { kind: "not_found", opKey: params.opKey };
          case "found_running":
          case "found_completed": {
            switch (value.attempt) {
              case "earlier":
                return { kind: "earlier_attempt_active", opKey: params.opKey };
              case "later":
                return { kind: "stale_epoch_rejected", opKey: params.opKey };
              case "same":
                break;
              default: {
                const _exhaustiveAttempt: never = value.attempt;
                throw new Error(`Unhandled reconcile attempt order: ${String(_exhaustiveAttempt)}`);
              }
            }
            if (value.kind === "found_running") {
              return { kind: "found_running", opKey: params.opKey };
            }
            return value.outcome === "succeeded"
              ? { kind: "found_completed", opKey: params.opKey, outcome: "succeeded", headSha: value.headSha }
              : {
                  kind: "found_completed",
                  opKey: params.opKey,
                  outcome: "failed",
                  ...(value.reason !== null ? { reason: value.reason } : {}),
                };
          }
          default: {
            const _exhaustive: never = value;
            throw new Error(`Unhandled reconcile reply: ${JSON.stringify(_exhaustive)}`);
          }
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
