import { createHash, createHmac, randomUUID } from "node:crypto";

/**
 * Shared server-side client for ADR-344 Factory Orchestrator Worker privacy
 * endpoints (`POST /v1/privacy/tenants/:tenantId/{erase,export-manifest}`).
 *
 * Security & privacy invariants:
 * - Zero `import "server-only"` (preserves Vitest and esbuild server bundles).
 * - 3-state config gating: disabled no-op when both `FACTORY_ORCHESTRATOR_URL`
 *   and `PRIVACY_HMAC_SECRET` are unset (`PA-42 NOT LIVE`); fail-closed when
 *   half-configured or invalid URL.
 * - 9-field directional HMAC-SHA256 matching Worker `PRIVACY_HMAC_DOMAIN`.
 * - Pins `redirect: "error"` and bounded timeouts on every outbound `fetch()`.
 * - Never logs raw `tenantId` or `PRIVACY_HMAC_SECRET`.
 */

const PRIVACY_HMAC_DOMAIN = "soleur-factory/v1/privacy";
const PRIVACY_HMAC_DIRECTION = "control-plane-to-worker";
const SEGMENT_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;
const DEFAULT_TIMEOUT_MS = 15_000;
const MAX_ERASE_RETRIES = 3;
const DEFAULT_RETRY_DELAY_MS = 250;
const MAX_MANIFEST_PAGES = 200;

export type FactoryPrivacyConfig =
  | { readonly state: "disabled" }
  | {
      readonly state: "misconfigured";
      readonly reason: "factory_privacy_half_configured" | "factory_privacy_invalid_url";
    }
  | {
      readonly state: "enabled";
      readonly origin: string;
      readonly secret: string;
    };

export interface FactoryPrivacyFetchOptions {
  readonly fetcher?: (input: string, init?: RequestInit) => Promise<Response>;
  readonly timeoutMs?: number;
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
  | { readonly status: "error"; readonly reason: string };

export interface FactoryManifestArtifactEntry {
  readonly key: string;
  readonly retentionClass: "forensic-transcripts" | "structured-evidence" | "stage-manifests";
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

export function resolveFactoryPrivacyConfig(
  opts: { readonly allowLoopbackHttpForTest?: boolean } = {},
): FactoryPrivacyConfig {
  const rawUrl = (process.env.FACTORY_ORCHESTRATOR_URL ?? "").trim();
  const rawSecret = (process.env.PRIVACY_HMAC_SECRET ?? "").trim();

  if (rawUrl.length === 0 && rawSecret.length === 0) {
    return { state: "disabled" };
  }
  if (rawUrl.length === 0 || rawSecret.length === 0) {
    return { state: "misconfigured", reason: "factory_privacy_half_configured" };
  }

  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return { state: "misconfigured", reason: "factory_privacy_invalid_url" };
  }

  const isLoopback = parsed.hostname === "127.0.0.1" || parsed.hostname === "localhost";
  const httpsOk =
    parsed.protocol === "https:" ||
    (opts.allowLoopbackHttpForTest === true && isLoopback && parsed.protocol === "http:");
  if (
    !httpsOk ||
    parsed.username !== "" ||
    parsed.password !== "" ||
    parsed.hostname.endsWith(".")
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
  const timeoutSignal = AbortSignal.timeout(timeoutMs);
  if (externalSignal === undefined) {
    return timeoutSignal;
  }
  return AbortSignal.any([timeoutSignal, externalSignal]);
}

function sleep(ms: number): Promise<void> {
  if (ms <= 0) return Promise.resolve();
  return new Promise((resolve) => setTimeout(resolve, ms));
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
  const timeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  const retryDelayMs = opts.retryDelayMs ?? DEFAULT_RETRY_DELAY_MS;
  const nowMs = opts.nowMs ?? (() => Date.now());
  const path = `/v1/privacy/tenants/${normalizedTenant}/erase`;
  const url = `${config.origin}${path}`;
  const bodyText = "{}";

  let lastReason = "factory_privacy_erase_failed";
  for (let attempt = 0; attempt <= MAX_ERASE_RETRIES; attempt += 1) {
    const timestampSec = String(Math.floor(nowMs() / 1000));
    const nonce = randomUUID();
    const opKey = `erase:${nonce}`;
    const signature = signPrivacyRequest({
      secret: config.secret,
      path,
      timestampSec,
      nonce,
      opKey,
      bodyText,
    });

    let res: Response;
    try {
      res = await fetcher(url, {
        method: "POST",
        redirect: "error",
        signal: buildRequestSignal(timeoutMs, opts.signal),
        headers: {
          "content-type": "application/json",
          "soleur-op-key": opKey,
          "x-soleur-timestamp": timestampSec,
          "x-soleur-nonce": nonce,
          "x-soleur-execution-epoch": "0",
          "x-soleur-signature": signature,
        },
        body: bodyText,
      });
    } catch {
      return { status: "error", reason: "factory_privacy_transport_error" };
    }

    let parsed: unknown = null;
    try {
      parsed = await res.json();
    } catch {
      parsed = null;
    }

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
      return { status: "error", reason: "factory_privacy_malformed_response" };
    }

    const reason =
      isRecord(parsed) && typeof parsed["reason"] === "string"
        ? parsed["reason"]
        : `factory_privacy_http_${res.status}`;
    lastReason = reason;

    if (res.status === 503 && reason === "art17_purge_incomplete" && attempt < MAX_ERASE_RETRIES) {
      await sleep(retryDelayMs * (attempt + 1));
      continue;
    }

    return { status: "error", reason };
  }

  return { status: "error", reason: lastReason };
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
  const timeoutMs = opts.timeoutMs ?? DEFAULT_TIMEOUT_MS;
  const nowMs = opts.nowMs ?? (() => Date.now());
  const path = `/v1/privacy/tenants/${normalizedTenant}/export-manifest`;
  const url = `${config.origin}${path}`;
  const expectedKeyRe = new RegExp(`^v1/[^/]+/${normalizedTenant}/`);

  const artifacts: FactoryManifestArtifactEntry[] = [];
  let cursor: string | undefined;
  let erased = false;
  let pagesFetched = 0;

  for (let pageIdx = 0; pageIdx < MAX_MANIFEST_PAGES; pageIdx += 1) {
    const reqBodyObj: Record<string, unknown> = {};
    if (opts.maxItemsPerPage !== undefined) {
      reqBodyObj["maxItems"] = opts.maxItemsPerPage;
    }
    if (cursor !== undefined) {
      reqBodyObj["cursor"] = cursor;
    }
    const bodyText = JSON.stringify(reqBodyObj);
    const timestampSec = String(Math.floor(nowMs() / 1000));
    const nonce = randomUUID();
    const opKey = `export-manifest:${nonce}`;
    const signature = signPrivacyRequest({
      secret: config.secret,
      path,
      timestampSec,
      nonce,
      opKey,
      bodyText,
    });

    const res = await fetcher(url, {
      method: "POST",
      redirect: "error",
      signal: buildRequestSignal(timeoutMs, opts.signal),
      headers: {
        "content-type": "application/json",
        "soleur-op-key": opKey,
        "x-soleur-timestamp": timestampSec,
        "x-soleur-nonce": nonce,
        "x-soleur-execution-epoch": "0",
        "x-soleur-signature": signature,
      },
      body: bodyText,
    });

    if (res.status !== 200) {
      throw new Error(`Factory privacy export failed with HTTP ${res.status}`);
    }

    const parsed: unknown = await res.json();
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
        !expectedKeyRe.test(item["key"]) ||
        (item["retentionClass"] !== "forensic-transcripts" &&
          item["retentionClass"] !== "structured-evidence" &&
          item["retentionClass"] !== "stage-manifests") ||
        typeof item["projectId"] !== "string" ||
        typeof item["runId"] !== "string" ||
        typeof item["artifactId"] !== "string" ||
        typeof item["sizeBytes"] !== "number" ||
        typeof item["uploadedAtIso"] !== "string"
      ) {
        throw new Error("Factory privacy export cross_tenant_artifact_mismatch");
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
    if (typeof nextCursor !== "string" || nextCursor.length === 0 || nextCursor === cursor) {
      throw new Error("Factory privacy export stalled_cursor");
    }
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
