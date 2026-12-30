import { createHash, createHmac, randomUUID } from "node:crypto";

/**
 * Shared server-side client for ADR-344 Factory Orchestrator Worker privacy
 * endpoints (`POST /v1/privacy/tenants/:tenantId/{erase,export-manifest}`).
 *
 * Security & privacy invariants:
 * - Zero `import "server-only"` (preserves Vitest and esbuild server bundles).
 * - 3-state config gating: disabled no-op when both `FACTORY_ORCHESTRATOR_URL`
 *   and `PRIVACY_HMAC_SECRET` are unset (`PA-42 NOT LIVE`); fail-closed when
 *   half-configured or invalid URL (refuses private/metadata/prod hosts, non-443
 *   ports, embedded creds, and non-root paths/queries/fragments).
 * - 9-field directional HMAC-SHA256 matching Worker `PRIVACY_HMAC_DOMAIN`.
 * - Pins `redirect: "error"`, shared total deadline budgets, bounded response
 *   byte caps, and abortable retry backoff on every outbound `fetch()`.
 * - Never logs raw `tenantId` or `PRIVACY_HMAC_SECRET`.
 */

export const PRIVACY_HMAC_DOMAIN = "soleur-factory/v1/privacy";
export const PRIVACY_HMAC_DIRECTION = "control-plane-to-worker";
export const SEGMENT_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;
export const FACTORY_RETENTION_CLASSES = [
  "forensic-transcripts",
  "structured-evidence",
  "stage-manifests",
] as const;
export const PRODUCTION_FORBIDDEN_HOSTS: ReadonlySet<string> = new Set([
  "deploy.soleur.ai",
  "ssh.soleur.ai",
  "registry.soleur.ai",
  "app.soleur.ai",
  "deploy-web-1.soleur.ai",
  "deploy-web-2.soleur.ai",
  "deploy-bridge.soleur.ai",
]);

const PRIVATE_OR_METADATA_HOST_RE =
  /^(?:localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(?:1[6-9]|2\d|3[01])\.|0\.0\.0\.0|\[)/i;
const RESPONSE_TEXT_DECODER = new TextDecoder();
const SAFE_REASON_RE = /^[a-z0-9_]{1,64}$/;
const DEFAULT_TIMEOUT_MS = 15_000;
const DEFAULT_ERASE_TOTAL_TIMEOUT_MS = 20_000;
const DEFAULT_EXPORT_TOTAL_TIMEOUT_MS = 60_000;
const MAX_ERASE_RETRIES = 3;
const DEFAULT_RETRY_DELAY_MS = 250;
const MAX_MANIFEST_PAGES = 200;
const MAX_TOTAL_MANIFEST_ITEMS = 50_000;
const MAX_PRIVACY_RESPONSE_BYTES = 4 * 1024 * 1024;

export type FactoryRetentionClass = (typeof FACTORY_RETENTION_CLASSES)[number];

export type FactoryPrivacyConfig =
  | { readonly state: "disabled" }
  | {
      readonly state: "misconfigured";
      readonly reason: "factory_privacy_half_configured";
      readonly missingVar: "FACTORY_ORCHESTRATOR_URL" | "PRIVACY_HMAC_SECRET";
    }
  | {
      readonly state: "misconfigured";
      readonly reason: "factory_privacy_invalid_url";
    }
  | {
      readonly state: "enabled";
      readonly origin: string;
      readonly secret: string;
    };

export interface FactoryPrivacyFetchOptions {
  readonly fetcher?: (input: string, init?: RequestInit) => Promise<Response>;
  readonly timeoutMs?: number;
  readonly totalTimeoutMs?: number;
  readonly retryDelayMs?: number;
  readonly signal?: AbortSignal;
  readonly allowLoopbackHttpForTest?: boolean;
  readonly nowMs?: () => number;
}

export type FactoryEraseResult =
  | { readonly status: "skipped" }
  | {
      readonly status: "erased";
      readonly deletedCount: number;
      readonly pagesScanned: number;
      readonly tombstoneExpiresAtIso: string;
      readonly cancelledRunCount?: number;
      readonly postgresRowsDeleted?: number;
    }
  | {
      readonly status: "error";
      readonly reason: string;
      readonly attempts?: number;
      readonly httpStatus?: number;
      readonly errName?: string;
    };

export interface FactoryManifestArtifactEntry {
  readonly key: string;
  readonly retentionClass: FactoryRetentionClass;
  readonly projectId: string;
  readonly runId: string;
  readonly artifactId: string;
  readonly sizeBytes: number;
  readonly uploadedAtIso: string;
}

export type FactoryManifestExportResult =
  | { readonly status: "skipped" }
  | {
      readonly status: "exported";
      readonly schemaVersion: "1.0";
      readonly tenantId: string;
      readonly erased: boolean;
      readonly pagesFetched: number;
      readonly artifacts: readonly FactoryManifestArtifactEntry[];
    };

export type FactoryDsarArtifactResult =
  | { readonly status: "skipped" }
  | {
      readonly status: "ready";
      readonly archivePath: "factory-orchestrator/manifest.json";
      readonly payload: {
        readonly schemaVersion: "1.0";
        readonly tenantId: string;
        readonly erased: boolean;
        readonly pagesFetched: number;
        readonly artifacts: readonly FactoryManifestArtifactEntry[];
      };
    };

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isRetentionClass(value: unknown): value is FactoryRetentionClass {
  return (
    value === "forensic-transcripts" ||
    value === "structured-evidence" ||
    value === "stage-manifests"
  );
}

function sanitizeUpstreamReason(raw: unknown, fallback: string): string {
  if (typeof raw === "string" && SAFE_REASON_RE.test(raw)) {
    return raw;
  }
  return fallback;
}

export function resolveFactoryPrivacyConfig(
  opts: { readonly allowLoopbackHttpForTest?: boolean } = {},
): FactoryPrivacyConfig {
  const rawUrl = (process.env.FACTORY_ORCHESTRATOR_URL ?? "").trim();
  const rawSecret = (process.env.PRIVACY_HMAC_SECRET ?? "").trim();

  if (rawUrl.length === 0 && rawSecret.length === 0) {
    return { state: "disabled" };
  }
  if (rawUrl.length === 0 || rawSecret.length === 0) {
    return {
      state: "misconfigured",
      reason: "factory_privacy_half_configured",
      missingVar: rawUrl.length === 0 ? "FACTORY_ORCHESTRATOR_URL" : "PRIVACY_HMAC_SECRET",
    };
  }

  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return { state: "misconfigured", reason: "factory_privacy_invalid_url" };
  }

  const host = parsed.hostname.toLowerCase();
  const isLoopback = host === "127.0.0.1" || host === "localhost";
  const allowLoopback = opts.allowLoopbackHttpForTest === true && isLoopback;
  const httpsOk =
    parsed.protocol === "https:" || (allowLoopback && parsed.protocol === "http:");
  const portOk =
    allowLoopback || parsed.port === "" || parsed.port === "443";
  const pathOk =
    (parsed.pathname === "" || parsed.pathname === "/") &&
    parsed.search === "" &&
    parsed.hash === "";
  const hostSafe =
    !host.endsWith(".") &&
    !PRODUCTION_FORBIDDEN_HOSTS.has(host) &&
    (allowLoopback || !PRIVATE_OR_METADATA_HOST_RE.test(host));

  if (
    !httpsOk ||
    !portOk ||
    !pathOk ||
    !hostSafe ||
    parsed.username !== "" ||
    parsed.password !== ""
  ) {
    return { state: "misconfigured", reason: "factory_privacy_invalid_url" };
  }

  return { state: "enabled", origin: parsed.origin, secret: rawSecret };
}

function signPrivacyRequest(input: {
  readonly secret: string;
  readonly path: string;
  readonly timestampSec: string;
  readonly nonce: string;
  readonly opKey: string;
  readonly bodyText: string;
}): string {
  const bodySha256Hex = createHash("sha256").update(input.bodyText, "utf8").digest("hex");
  const canonical = [
    PRIVACY_HMAC_DOMAIN,
    PRIVACY_HMAC_DIRECTION,
    "POST",
    input.path,
    input.timestampSec,
    input.nonce,
    input.opKey,
    "0",
    bodySha256Hex,
  ].join("\n");
  return createHmac("sha256", input.secret).update(canonical, "utf8").digest("hex");
}

function buildRequestSignal(timeoutMs: number, externalSignal?: AbortSignal): AbortSignal {
  const timeoutSignal = AbortSignal.timeout(Math.max(1, timeoutMs));
  if (externalSignal === undefined) {
    return timeoutSignal;
  }
  return AbortSignal.any([timeoutSignal, externalSignal]);
}

function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  if (ms <= 0 || signal?.aborted) return Promise.resolve();
  return new Promise((resolve) => {
    const onAbort = () => {
      clearTimeout(timer);
      resolve();
    };
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

async function readBoundedJson(
  res: Response,
  maxBytes: number,
): Promise<{ readonly ok: true; readonly data: unknown } | { readonly ok: false; readonly reason: string }> {
  const cl = res.headers.get("content-length");
  if (cl !== null) {
    const declared = Number(cl);
    if (Number.isFinite(declared) && declared > maxBytes) {
      await res.body?.cancel().catch(() => undefined);
      return { ok: false, reason: "response_too_large" };
    }
  }
  let text: string;
  if (res.body !== null) {
    const reader = res.body.getReader();
    const chunks: Uint8Array[] = [];
    let total = 0;
    try {
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        if (value === undefined) continue;
        total += value.byteLength;
        if (total > maxBytes) {
          await reader.cancel().catch(() => undefined);
          return { ok: false, reason: "response_too_large" };
        }
        chunks.push(value);
      }
    } catch {
      await reader.cancel().catch(() => undefined);
      return { ok: false, reason: "body_read_error" };
    } finally {
      reader.releaseLock();
    }
    const merged = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      merged.set(chunk, offset);
      offset += chunk.byteLength;
    }
    text = RESPONSE_TEXT_DECODER.decode(merged);
  } else {
    text = "";
  }
  try {
    return { ok: true, data: JSON.parse(text) as unknown };
  } catch {
    return { ok: false, reason: "invalid_json" };
  }
}

async function postSignedPrivacyRequest(input: {
  readonly origin: string;
  readonly secret: string;
  readonly path: string;
  readonly opPrefix: string;
  readonly bodyText: string;
  readonly fetcher: (input: string, init?: RequestInit) => Promise<Response>;
  readonly timeoutMs: number;
  readonly signal?: AbortSignal;
  readonly nowMs: () => number;
}): Promise<Response> {
  const timestampSec = String(Math.floor(input.nowMs() / 1000));
  const nonce = randomUUID();
  const opKey = `${input.opPrefix}:${nonce}`;
  const signature = signPrivacyRequest({
    secret: input.secret,
    path: input.path,
    timestampSec,
    nonce,
    opKey,
    bodyText: input.bodyText,
  });

  return input.fetcher(`${input.origin}${input.path}`, {
    method: "POST",
    redirect: "error",
    signal: buildRequestSignal(input.timeoutMs, input.signal),
    headers: {
      "content-type": "application/json",
      "soleur-op-key": opKey,
      "x-soleur-timestamp": timestampSec,
      "x-soleur-nonce": nonce,
      "x-soleur-execution-epoch": "0",
      "x-soleur-signature": signature,
    },
    body: input.bodyText,
  });
}

export async function eraseFactoryTenant(
  tenantId: string,
  opts: FactoryPrivacyFetchOptions = {},
): Promise<FactoryEraseResult> {
  const config = resolveFactoryPrivacyConfig({
    allowLoopbackHttpForTest: opts.allowLoopbackHttpForTest === true,
  });
  if (config.state === "disabled") {
    return { status: "skipped" };
  }
  if (config.state === "misconfigured") {
    return { status: "error", reason: config.reason };
  }

  const normalizedTenant = tenantId.trim().toLowerCase();
  if (!SEGMENT_ID_RE.test(normalizedTenant)) {
    return { status: "error", reason: "invalid_tenant_id" };
  }

  const fetcher = opts.fetcher ?? ((input: string, init?: RequestInit) => fetch(input, init));
  const perAttemptTimeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  const totalTimeoutMs = opts.totalTimeoutMs ?? DEFAULT_ERASE_TOTAL_TIMEOUT_MS;
  const retryDelayMs = opts.retryDelayMs ?? DEFAULT_RETRY_DELAY_MS;
  const nowMs = opts.nowMs ?? (() => Date.now());
  const deadlineMs = Date.now() + totalTimeoutMs;
  const path = `/v1/privacy/tenants/${normalizedTenant}/erase`;
  const bodyText = "{}";

  let lastReason = "factory_privacy_erase_failed";
  let lastHttpStatus: number | undefined;
  let attempts = 0;

  for (let attempt = 0; attempt <= MAX_ERASE_RETRIES; attempt += 1) {
    if (opts.signal?.aborted) {
      return {
        status: "error",
        reason: "factory_privacy_transport_error",
        attempts,
        errName: "AbortError",
      };
    }
    const remainingMs = deadlineMs - Date.now();
    if (remainingMs <= 0) {
      return {
        status: "error",
        reason: attempts > 0 ? lastReason : "factory_privacy_deadline_exceeded",
        attempts,
        ...(lastHttpStatus !== undefined ? { httpStatus: lastHttpStatus } : {}),
        errName: "TimeoutError",
      };
    }

    attempts += 1;
    let res: Response;
    try {
      res = await postSignedPrivacyRequest({
        origin: config.origin,
        secret: config.secret,
        path,
        opPrefix: "erase",
        bodyText,
        fetcher,
        timeoutMs: Math.min(perAttemptTimeoutMs, remainingMs),
        ...(opts.signal !== undefined ? { signal: opts.signal } : {}),
        nowMs,
      });
    } catch (err) {
      return {
        status: "error",
        reason: "factory_privacy_transport_error",
        attempts,
        errName: err instanceof Error ? err.name : typeof err,
      };
    }

    lastHttpStatus = res.status;
    const jsonRes = await readBoundedJson(res, MAX_PRIVACY_RESPONSE_BYTES);
    if (res.status === 200 && !jsonRes.ok) {
      return {
        status: "error",
        reason: `factory_privacy_${jsonRes.reason}`,
        attempts,
        httpStatus: 200,
      };
    }
    const parsed = jsonRes.ok ? jsonRes.data : null;

    if (res.status === 200 && isRecord(parsed)) {
      if (
        parsed["status"] === "erased" &&
        parsed["verifiedEmpty"] === true &&
        parsed["tenantId"] === normalizedTenant &&
        typeof parsed["deletedCount"] === "number" &&
        typeof parsed["pagesScanned"] === "number" &&
        typeof parsed["tombstoneExpiresAtIso"] === "string"
      ) {
        return {
          status: "erased",
          deletedCount: parsed["deletedCount"],
          pagesScanned: parsed["pagesScanned"],
          tombstoneExpiresAtIso: parsed["tombstoneExpiresAtIso"],
          ...(typeof parsed["cancelledRunCount"] === "number"
            ? { cancelledRunCount: parsed["cancelledRunCount"] }
            : {}),
          ...(typeof parsed["postgresRowsDeleted"] === "number"
            ? { postgresRowsDeleted: parsed["postgresRowsDeleted"] }
            : {}),
        };
      }
      return {
        status: "error",
        reason: "factory_privacy_malformed_response",
        attempts,
        httpStatus: 200,
      };
    }

    const reason = sanitizeUpstreamReason(
      isRecord(parsed) ? parsed["reason"] : undefined,
      `factory_privacy_http_${res.status}`,
    );
    lastReason = reason;

    if (res.status === 503 && reason === "art17_purge_incomplete" && attempt < MAX_ERASE_RETRIES) {
      const sleepMs = Math.min(retryDelayMs * (attempt + 1), Math.max(0, deadlineMs - Date.now()));
      await sleep(sleepMs, opts.signal);
      continue;
    }

    return {
      status: "error",
      reason,
      attempts,
      httpStatus: res.status,
    };
  }

  return {
    status: "error",
    reason: lastReason,
    attempts,
    ...(lastHttpStatus !== undefined ? { httpStatus: lastHttpStatus } : {}),
  };
}

export async function exportFactoryTenantManifest(
  tenantId: string,
  opts: FactoryPrivacyFetchOptions & { readonly maxItemsPerPage?: number } = {},
): Promise<FactoryManifestExportResult> {
  const config = resolveFactoryPrivacyConfig({
    allowLoopbackHttpForTest: opts.allowLoopbackHttpForTest === true,
  });
  if (config.state === "disabled") {
    return { status: "skipped" };
  }
  if (config.state === "misconfigured") {
    throw new Error(`Factory privacy export misconfigured: ${config.reason}`);
  }

  const normalizedTenant = tenantId.trim().toLowerCase();
  if (!SEGMENT_ID_RE.test(normalizedTenant)) {
    throw new Error("Factory privacy export invalid_tenant_id");
  }

  const fetcher = opts.fetcher ?? ((input: string, init?: RequestInit) => fetch(input, init));
  const perAttemptTimeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  const totalTimeoutMs = opts.totalTimeoutMs ?? DEFAULT_EXPORT_TOTAL_TIMEOUT_MS;
  const nowMs = opts.nowMs ?? (() => Date.now());
  const deadlineMs = Date.now() + totalTimeoutMs;
  const path = `/v1/privacy/tenants/${normalizedTenant}/export-manifest`;

  const artifacts: FactoryManifestArtifactEntry[] = [];
  const seenCursors = new Set<string>();
  let cursor: string | undefined;
  let erased = false;
  let pagesFetched = 0;

  for (let pageIdx = 0; pageIdx < MAX_MANIFEST_PAGES; pageIdx += 1) {
    const remainingMs = deadlineMs - Date.now();
    if (remainingMs <= 0) {
      throw new Error("Factory privacy export deadline_exceeded");
    }

    const reqBodyObj: Record<string, unknown> = {};
    if (opts.maxItemsPerPage !== undefined) {
      reqBodyObj["maxItems"] = opts.maxItemsPerPage;
    }
    if (cursor !== undefined) {
      reqBodyObj["cursor"] = cursor;
    }
    const bodyText = JSON.stringify(reqBodyObj);

    const res = await postSignedPrivacyRequest({
      origin: config.origin,
      secret: config.secret,
      path,
      opPrefix: "export-manifest",
      bodyText,
      fetcher,
      timeoutMs: Math.min(perAttemptTimeoutMs, remainingMs),
      ...(opts.signal !== undefined ? { signal: opts.signal } : {}),
      nowMs,
    });

    if (res.status !== 200) {
      const errJson = await readBoundedJson(res, 64 * 1024);
      const errReason = sanitizeUpstreamReason(
        errJson.ok && isRecord(errJson.data) ? errJson.data["reason"] : undefined,
        `http_${res.status}`,
      );
      throw new Error(`Factory privacy export failed with HTTP ${res.status} (${errReason})`);
    }

    const jsonRes = await readBoundedJson(res, MAX_PRIVACY_RESPONSE_BYTES);
    if (!jsonRes.ok) {
      throw new Error(`Factory privacy export ${jsonRes.reason}`);
    }
    const parsed = jsonRes.data;
    if (!isRecord(parsed)) {
      throw new Error("Factory privacy export returned non-object payload");
    }
    if (parsed["schemaVersion"] !== "1.0" || parsed["tenantId"] !== normalizedTenant) {
      throw new Error("Factory privacy export cross_tenant_mismatch");
    }
    if (typeof parsed["erased"] !== "boolean" || typeof parsed["truncated"] !== "boolean") {
      throw new Error("Factory privacy export malformed_page_metadata");
    }
    if (!Array.isArray(parsed["artifacts"])) {
      throw new Error("Factory privacy export malformed_artifacts_list");
    }

    erased = parsed["erased"];
    pagesFetched += 1;

    for (const item of parsed["artifacts"]) {
      if (
        !isRecord(item) ||
        typeof item["key"] !== "string" ||
        !isRetentionClass(item["retentionClass"]) ||
        typeof item["projectId"] !== "string" ||
        !SEGMENT_ID_RE.test(item["projectId"]) ||
        typeof item["runId"] !== "string" ||
        !SEGMENT_ID_RE.test(item["runId"]) ||
        typeof item["artifactId"] !== "string" ||
        !SEGMENT_ID_RE.test(item["artifactId"]) ||
        typeof item["sizeBytes"] !== "number" ||
        typeof item["uploadedAtIso"] !== "string"
      ) {
        throw new Error("Factory privacy export cross_tenant_artifact_mismatch");
      }
      const expectedKey = `v1/${item["retentionClass"]}/${normalizedTenant}/${item["projectId"]}/${item["runId"]}/${item["artifactId"]}.json`;
      if (item["key"] !== expectedKey) {
        throw new Error("Factory privacy export cross_tenant_artifact_mismatch");
      }
      if (artifacts.length >= MAX_TOTAL_MANIFEST_ITEMS) {
        throw new Error("Factory privacy export item_cap_exceeded");
      }
      artifacts.push({
        key: item["key"],
        retentionClass: item["retentionClass"],
        projectId: item["projectId"],
        runId: item["runId"],
        artifactId: item["artifactId"],
        sizeBytes: item["sizeBytes"],
        uploadedAtIso: item["uploadedAtIso"],
      });
    }

    if (parsed["truncated"] === false) {
      return {
        status: "exported",
        schemaVersion: "1.0",
        tenantId: normalizedTenant,
        erased,
        pagesFetched,
        artifacts,
      };
    }

    const nextCursor = parsed["nextCursor"];
    if (
      typeof nextCursor !== "string" ||
      nextCursor.length === 0 ||
      nextCursor === cursor ||
      seenCursors.has(nextCursor)
    ) {
      throw new Error("Factory privacy export stalled_cursor");
    }
    seenCursors.add(nextCursor);
    cursor = nextCursor;
  }

  throw new Error("Factory privacy export page_cap_exceeded");
}

export async function buildFactoryOrchestratorDsarArtifact(
  tenantId: string,
  opts: FactoryPrivacyFetchOptions & { readonly maxItemsPerPage?: number } = {},
): Promise<FactoryDsarArtifactResult> {
  const res = await exportFactoryTenantManifest(tenantId, opts);
  if (res.status === "skipped") {
    return { status: "skipped" };
  }
  return {
    status: "ready",
    archivePath: "factory-orchestrator/manifest.json",
    payload: {
      schemaVersion: res.schemaVersion,
      tenantId: res.tenantId,
      erased: res.erased,
      pagesFetched: res.pagesFetched,
      artifacts: res.artifacts,
    },
  };
}
