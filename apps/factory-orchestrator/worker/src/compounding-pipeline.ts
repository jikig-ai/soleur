/**
 * Gate 1 Ask #3: Cloudflare Queues (EU) + Cloudflare R2 (EU) async compounding
 * pipeline, retention-class-first ArtifactStore with 30d/90d lifecycle TTL,
 * linear-time pre-LLM redaction, $0 novelty gate, paginated trailing-`/` Art. 17
 * purge, and erased-tenant write tombstones.
 */

import {
  CONTROL_OR_SEP_RE,
  GuardRefusalError,
  MAX_ARTIFACT_INPUT_BYTES,
  MAX_ORCHESTRATOR_ENVELOPE_BYTES,
  R2_ARTIFACT_KEY_RE,
  SECRET_PATTERNS,
  SEGMENT_ID_RE,
  UTF8_ENCODER,
  assertMinimalOrchestratorPayload,
  assertSegmentId,
  bytesToHex,
  detectSensitivePatternClass,
  findNextEmailRange,
  isRecord,
  isRetentionClass,
  type ArtifactManifest,
  type ArtifactRetentionClass,
  type ArtifactStore,
  type CompoundingMessage,
  type CompoundingQueue,
  type MinimalOrchestratorEnvelope,
  type TelemetrySink,
  type TenantManifestArtifactEntry,
  type TenantManifestExport,
  type TenantManifestExportOptions,
  type TenantPurgeOptions,
  type TenantPurgeResult,
} from "./contracts.ts";
import { tenantIdHash as contractTenantIdHash } from "../../contract/canonical-hmac.ts";
import { isSha256Hex } from "../../contract/runner-wire.ts";

export interface R2ObjectPort {
  readonly key: string;
  readonly size: number;
  readonly uploaded: Date;
  /** The unquoted entity tag, as {@link R2BucketPort.putIfUnchanged} takes it. */
  readonly etag: string;
  text(): Promise<string>;
}

export interface R2ListResultPort {
  readonly objects: ReadonlyArray<{ readonly key: string; readonly size: number; readonly uploaded: Date }>;
  readonly truncated: boolean;
  readonly cursor?: string;
}

export interface R2BucketPort {
  readonly jurisdiction: string;
  put(key: string, value: string): Promise<{ readonly key: string; readonly size: number }>;
  /**
   * Writes only when the stored object still carries `etag`, or, with `null`, only when the key
   * is absent. Resolves `false` when the condition refused the write.
   */
  putIfUnchanged(key: string, value: string, etag: string | null): Promise<boolean>;
  get(key: string): Promise<R2ObjectPort | null>;
  delete(keys: string | ReadonlyArray<string>): Promise<void>;
  list(options?: { readonly prefix?: string; readonly cursor?: string; readonly limit?: number }): Promise<R2ListResultPort>;
}

export interface QueueMessagePort<T = unknown> {
  readonly id: string;
  readonly body: T;
  readonly attempts: number;
  readonly timestamp: Date;
  ack(): void;
  retry(options?: { readonly delaySeconds?: number }): void;
}

export interface QueueBatchPort<T = unknown> {
  readonly queue: string;
  readonly messages: ReadonlyArray<QueueMessagePort<T>>;
}

export interface QueueBindingPort<T = unknown> {
  readonly jurisdiction: string;
  send(body: T): Promise<void>;
}

/** Bounded 30-day TTL for erased-tenant tombstones (matches storage.tf erased-tenants-30d). */
export const ERASED_TENANT_TOMBSTONE_TTL_MS = 30 * 24 * 60 * 60 * 1000;

/** R2 key prefix for pseudonymous (SHA-256) erased-tenant tombstones (matches storage.tf). */
export const TOMBSTONE_PREFIX = "v1/erased-tenants/";

/** Compile-time exhaustive retention-class table (alphabetical order matches storage.tf). */
const RETENTION_CLASS_WITNESS: Readonly<Record<ArtifactRetentionClass, true>> = {
  "forensic-transcripts": true,
  "stage-manifests": true,
  "structured-evidence": true,
};

/** Exhaustive alphabetical retention-class list for sweep & DSAR manifest export. */
export const ALL_RETENTION_CLASSES: ReadonlyArray<ArtifactRetentionClass> = (
  Object.keys(RETENTION_CLASS_WITNESS) as Array<ArtifactRetentionClass>
).sort();

/** Default per-invocation R2 list-page budget for purgeTenantArtifacts (stays well under CF 1,000-subrequest limit). */
export const PURGE_DEFAULT_MAX_PAGES = 200;

/** Defensive upper bound on R2 list() calls per exportTenantManifest invocation. */
const EXPORT_MAX_LIST_CALLS = 200;
const R2_MAX_BATCH_SIZE = 1000;
const EXPORT_MANIFEST_DEFAULT_MAX_ITEMS = 1000;
const EXPORT_MANIFEST_HARD_MAX_ITEMS = 5000;
const EXPORT_CURSOR_MAX_LEN = 1024;
const EXPORT_CURSOR_RE = /^v1:(\d+)(?::(.+))?$/;
const MAX_PEM_BLOCK_LEN = 16_384;
const PEM_BEGIN_MARKER = "-----BEGIN ";
const PEM_PRIVATE_SUFFIX = "PRIVATE KEY-----";
const PEM_END_MARKER = "-----END ";

/** The erased-tenant tombstone key of a tenant hash (F19: the key holds the hash only). */
function buildTombstoneKeyForHash(tenantIdHash: string): string {
  return `${TOMBSTONE_PREFIX}${assertTenantIdHash(tenantIdHash)}.tombstone`;
}

async function deriveTombstoneIdentity(
  tenantId: string,
): Promise<{ readonly cleanTenant: string; readonly key: string; readonly tenantIdHash: string }> {
  const cleanTenant = assertSegmentId(tenantId, "tenantId");
  const tenantIdHash = await contractTenantIdHash(cleanTenant);
  return { cleanTenant, key: buildTombstoneKeyForHash(tenantIdHash), tenantIdHash };
}

/**
 * Builds the pseudonymous (GDPR Art. 4(5)) erased-tenant tombstone key using a
 * SHA-256 digest of the validated `tenantId`, avoiding raw tenant IDs in R2 keys.
 */
export async function buildErasedTenantTombstoneKey(tenantId: string): Promise<string> {
  return (await deriveTombstoneIdentity(tenantId)).key;
}

function assertTenantIdHash(tenantIdHash: string): string {
  if (!isSha256Hex(tenantIdHash)) {
    throw new GuardRefusalError("invalid_segment_id", 400, "tenantIdHash must be 64 lowercase hex");
  }
  return tenantIdHash;
}

/**
 * The runner purge receipt key (ADR-352 F19): under `v1/erased-tenants/`, so the existing
 * `erased-tenants-30d` lifecycle rule expires it; the key holds the hash only.
 */
export function buildRunnerPurgeReceiptKey(tenantIdHash: string): string {
  return `${TOMBSTONE_PREFIX}${assertTenantIdHash(tenantIdHash)}.runner-receipt.json`;
}

/** The runner purge receipt body (hash only, F19). */
export interface RunnerPurgeReceipt {
  readonly tenantIdHash: string;
  readonly result: "runner-acknowledged" | "runner-unacknowledged";
  readonly attempts: number;
  /** Earliest instance start seen in this erasure cycle (ISO 8601). */
  readonly firstAt: string;
  /**
   * Start of the last purge attempt, or of the instance when it made none (ISO 8601). The receipt says something about an erase only when
   * this is not before the `erasedAtIso` of the tenant's tombstone.
   */
  readonly lastAt: string;
}

/** Parses a stored receipt; `null` unless it is this tenant's and every field is well formed. */
function parseRunnerPurgeReceipt(text: string, tenantIdHash: string): RunnerPurgeReceipt | null {
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    return null;
  }
  if (!isRecord(parsed) || parsed["tenantIdHash"] !== tenantIdHash) return null;
  const { result, attempts, firstAt, lastAt } = parsed;
  if (result !== "runner-acknowledged" && result !== "runner-unacknowledged") return null;
  if (typeof attempts !== "number" || !Number.isSafeInteger(attempts) || attempts < 0) return null;
  if (typeof firstAt !== "string" || !Number.isFinite(Date.parse(firstAt))) return null;
  if (typeof lastAt !== "string" || !Number.isFinite(Date.parse(lastAt))) return null;
  return { tenantIdHash, result, attempts, firstAt, lastAt };
}

/**
 * Builds a retention-class-first R2 key compatible with Cloudflare R2 leading-prefix
 * lifecycle rules: `v1/${retentionClass}/${tenantId}/${projectId}/${runId}/${artifactId}.json`.
 */
export function buildArtifactKey(
  retentionClass: ArtifactRetentionClass,
  tenantId: string,
  projectId: string,
  runId: string,
  artifactId: string,
): string {
  if (!isRetentionClass(retentionClass)) {
    throw new GuardRefusalError("invalid_segment_id", 400, "Invalid artifact retentionClass");
  }
  const t = assertSegmentId(tenantId, "tenantId");
  const p = assertSegmentId(projectId, "projectId");
  const r = assertSegmentId(runId, "runId");
  const a = assertSegmentId(artifactId, "artifactId");
  return `v1/${retentionClass}/${t}/${p}/${r}/${a}.json`;
}

/**
 * Computes lowercase hex SHA-256 of a UTF-8 string. Tenant hashes in this module come from the
 * shared contract's `tenantIdHash`, which is byte for byte this function (parity pinned in
 * `test/canonical-hmac-contract.test.ts`), so tombstone keys and the runner agree.
 */
export async function sha256HexString(input: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", UTF8_ENCODER.encode(input));
  return bytesToHex(new Uint8Array(digest));
}

function isPemLabelChar(code: number): boolean {
  return (
    (code >= 65 && code <= 90) || // A-Z
    (code >= 48 && code <= 57) || // 0-9
    code === 32 // space
  );
}

/** Strictly O(1) bounded PEM header matcher (at most 32 label chars scanned). */
function matchPemHeader(input: string, start: number, marker: string): number {
  if (!input.startsWith(marker, start)) return -1;
  const labelStart = start + marker.length;
  const maxLabelEnd = Math.min(input.length, labelStart + 32);
  for (let i = labelStart; i <= maxLabelEnd; i += 1) {
    if (input.startsWith(PEM_PRIVATE_SUFFIX, i)) {
      return i + PEM_PRIVATE_SUFFIX.length;
    }
    if (i === maxLabelEnd || !isPemLabelChar(input.charCodeAt(i))) {
      return -1;
    }
  }
  return -1;
}

/**
 * Strictly O(N) two-pointer PEM private key redactor (eliminates regex backtracking
 * on repeated `-----BEGIN PRIVATE KEY-----` banners without matching `-----END` footers).
 */
function redactPemBlocksLinear(input: string): { readonly text: string; readonly count: number } {
  let cursor = input.indexOf(PEM_BEGIN_MARKER);
  if (cursor === -1) {
    return { text: input, count: 0 };
  }

  let out = "";
  let pos = 0;
  let count = 0;
  // Monotonic pointer for END markers so each character of `input` is scanned at most once (strictly O(N)).
  let nextEnd = input.indexOf(PEM_END_MARKER, cursor);

  while (cursor !== -1) {
    const headerEnd = matchPemHeader(input, cursor, PEM_BEGIN_MARKER);
    if (headerEnd === -1) {
      cursor = input.indexOf(PEM_BEGIN_MARKER, cursor + PEM_BEGIN_MARKER.length);
      continue;
    }

    const nextBegin = input.indexOf(PEM_BEGIN_MARKER, headerEnd);
    const searchLimit = Math.min(
      input.length,
      headerEnd + MAX_PEM_BLOCK_LEN,
      nextBegin === -1 ? input.length : nextBegin,
    );

    let endBlockAt = headerEnd;
    while (nextEnd !== -1 && nextEnd < headerEnd) {
      nextEnd = input.indexOf(PEM_END_MARKER, nextEnd + PEM_END_MARKER.length);
    }
    while (nextEnd !== -1 && nextEnd < searchLimit) {
      const footerEnd = matchPemHeader(input, nextEnd, PEM_END_MARKER);
      if (footerEnd !== -1 && footerEnd <= searchLimit + PEM_END_MARKER.length + 32 + PEM_PRIVATE_SUFFIX.length) {
        endBlockAt = footerEnd;
        nextEnd = input.indexOf(PEM_END_MARKER, footerEnd);
        break;
      }
      nextEnd = input.indexOf(PEM_END_MARKER, nextEnd + PEM_END_MARKER.length);
    }

    out += input.slice(pos, cursor);
    out += "[REDACTED:pem_private_key]";
    count += 1;
    pos = endBlockAt;
    if (nextBegin === -1) {
      cursor = -1;
    } else {
      cursor = nextBegin >= pos ? nextBegin : input.indexOf(PEM_BEGIN_MARKER, pos);
    }
  }

  out += input.slice(pos);
  return { text: out, count };
}

/**
 * Linear-time email redactor sharing single-source `findNextEmailRange` with
 * `contracts.ts` so detector and redactor can never drift.
 */
function redactEmailsLinear(input: string): { readonly text: string; readonly count: number } {
  let match = findNextEmailRange(input, 0);
  if (match === null) {
    return { text: input, count: 0 };
  }

  let out = "";
  let pos = 0;
  let count = 0;
  while (match !== null) {
    out += input.slice(pos, match.start);
    out += "[REDACTED:email_address]";
    count += 1;
    pos = match.end;
    match = findNextEmailRange(input, pos);
  }
  out += input.slice(pos);
  return { text: out, count };
}

const REDACTION_RULES: ReadonlyArray<{
  readonly kind: string;
  readonly re: RegExp;
}> = SECRET_PATTERNS.filter((p) => p.kind !== "pem_private_key").map((p) => ({
  kind: p.kind,
  re: p.replaceRe,
}));

export interface RedactionResult {
  readonly redacted: true;
  readonly sanitized: string;
  readonly redactionCount: number;
  readonly classesRedacted: ReadonlyArray<string>;
}

/**
 * Sole pre-LLM redaction and assertion chokepoint for R2 ArtifactStore writes.
 * Enforces `<=256 KB` byte ceiling, runs linear-time redaction, and verifies zero
 * residual secret/PII patterns remain before returning. Never echoes secret text.
 */
export function redactAndAssertArtifactPayload(
  rawContent: string,
  opts: { readonly telemetry?: TelemetrySink } = {},
): RedactionResult {
  const sizeBytes = UTF8_ENCODER.encode(rawContent).byteLength;
  if (sizeBytes > MAX_ARTIFACT_INPUT_BYTES) {
    opts.telemetry?.emit({
      event: "redaction_refusal",
      level: "error",
      reason: "artifact_too_large",
      surface: "r2_artifact_store",
      extra: { sizeBytes },
    });
    throw new GuardRefusalError(
      "artifact_too_large",
      413,
      `Artifact payload exceeds ${MAX_ARTIFACT_INPUT_BYTES} byte limit`,
      { sizeBytes },
    );
  }

  let sanitized = rawContent;
  let redactionCount = 0;
  const classes = new Set<string>();

  const pemPass = redactPemBlocksLinear(sanitized);
  if (pemPass.count > 0) {
    sanitized = pemPass.text;
    redactionCount += pemPass.count;
    classes.add("pem_private_key");
  }

  for (const rule of REDACTION_RULES) {
    rule.re.lastIndex = 0;
    sanitized = sanitized.replace(rule.re, () => {
      redactionCount += 1;
      classes.add(rule.kind);
      return `[REDACTED:${rule.kind}]`;
    });
  }

  const emailPass = redactEmailsLinear(sanitized);
  if (emailPass.count > 0) {
    sanitized = emailPass.text;
    redactionCount += emailPass.count;
    classes.add("email_address");
  }

  // Strip control characters except tab/LF/CR (escape-only unicode separators per cq-regex-unicode-separators-escape-only)
  sanitized = sanitized.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\u2028\u2029]/g, " ");

  const residual = detectSensitivePatternClass(sanitized);
  if (residual !== null) {
    opts.telemetry?.emit({
      event: "redaction_refusal",
      level: "error",
      reason: "unredacted_artifact_refused",
      surface: "r2_artifact_store",
      extra: { patternClass: residual },
    });
    throw new GuardRefusalError(
      "unredacted_artifact_refused",
      422,
      `Residual sensitive pattern (${residual}) detected after redaction`,
      { patternClass: residual },
    );
  }

  return {
    redacted: true,
    sanitized,
    redactionCount,
    classesRedacted: [...classes],
  };
}

/**
 * EU-jurisdiction Cloudflare R2 implementation of provider-agnostic `ArtifactStore`.
 */
export class CloudflareR2ArtifactStore implements ArtifactStore {
  private readonly bucket: R2BucketPort;
  private readonly telemetry: TelemetrySink | undefined;
  private readonly nowMs: () => number;

  constructor(bucket: R2BucketPort, telemetry?: TelemetrySink, nowMs?: () => number) {
    if (bucket.jurisdiction !== "eu") {
      throw new GuardRefusalError(
        "non_eu_jurisdiction_refused",
        403,
        `CloudflareR2ArtifactStore: bucket jurisdiction must be "eu" (got ${bucket.jurisdiction})`,
      );
    }
    this.bucket = bucket;
    this.telemetry = telemetry;
    this.nowMs = nowMs ?? (() => Date.now());
  }

  private emitTombstoneFailClosed(tenantIdHash: string): true {
    this.telemetry?.emit({
      event: "tombstone_parse_fail_closed",
      level: "error",
      reason: "tombstone_parse_fail_closed",
      surface: "r2_artifact_store",
      extra: { tenantIdHash },
    });
    return true;
  }

  private async readVerifiedTombstone(
    key: string,
    tenantIdHash: string,
  ): Promise<
    | { readonly state: "absent" }
    | { readonly state: "corrupt" }
    | {
        readonly state: "valid";
        readonly expiresAtIso: string;
        readonly expiresAtMs: number;
        /** `undefined` when `erasedAtIso` is missing or unreadable, which is not corruption. */
        readonly erasedAtMs: number | undefined;
      }
  > {
    const obj = await this.bucket.get(key);
    if (obj === null) {
      return { state: "absent" };
    }
    let parsed: unknown;
    try {
      parsed = JSON.parse(await obj.text());
    } catch {
      return { state: "corrupt" };
    }
    if (!isRecord(parsed)) {
      return { state: "corrupt" };
    }
    const storedHash = parsed["tenantIdHash"];
    const expiresAtIso = parsed["expiresAtIso"];
    if (
      storedHash !== tenantIdHash ||
      typeof expiresAtIso !== "string" ||
      expiresAtIso.length === 0 ||
      expiresAtIso.length > 64 ||
      CONTROL_OR_SEP_RE.test(expiresAtIso)
    ) {
      return { state: "corrupt" };
    }
    const expiresAtMs = Date.parse(expiresAtIso);
    if (!Number.isFinite(expiresAtMs)) {
      return { state: "corrupt" };
    }
    const erasedAtIso = parsed["erasedAtIso"];
    const erasedAt = typeof erasedAtIso === "string" ? Date.parse(erasedAtIso) : Number.NaN;
    return { state: "valid", expiresAtIso, expiresAtMs, erasedAtMs: Number.isFinite(erasedAt) ? erasedAt : undefined };
  }

  private assertCanonicalTenantKey(
    key: string,
    expectedClass: ArtifactRetentionClass,
    cleanTenant: string,
    tenantIdHash: string,
  ): { readonly projectId: string; readonly runId: string; readonly artifactId: string } {
    const parts = key.split("/");
    const projectId = parts[3];
    const runId = parts[4];
    const fileName = parts[5];
    if (
      CONTROL_OR_SEP_RE.test(key) ||
      !R2_ARTIFACT_KEY_RE.test(key) ||
      parts.length !== 6 ||
      parts[1] !== expectedClass ||
      parts[2] !== cleanTenant ||
      projectId === undefined ||
      runId === undefined ||
      fileName === undefined ||
      !fileName.endsWith(".json")
    ) {
      this.telemetry?.emit({
        event: "cross_tenant_read_refused",
        level: "error",
        reason: "cross_tenant_read_refused",
        surface: "r2_artifact_store",
        extra: { tenantIdHash, retentionClass: expectedClass },
      });
      throw new GuardRefusalError(
        "cross_tenant_read_refused",
        403,
        "Artifact key does not belong to requested tenant/retention class",
      );
    }
    return { projectId, runId, artifactId: fileName.slice(0, -".json".length) };
  }

  /**
   * Checks whether a tenant holds an active erased-tenant tombstone.
   *
   * Fails CLOSED (`true`) on corrupt JSON, mismatched `tenantIdHash`, or missing/invalid
   * `expiresAtIso` (never delegates to `contracts.ts › isTimestampExpiredOrInvalid()`, which
   * fails open on malformed timestamps). Returns `false` ONLY when no tombstone exists or
   * `this.nowMs() >= expiresAtMs` on a validly verified tombstone record.
   */
  async isTenantErased(tenantId: string): Promise<boolean> {
    const { key, tenantIdHash } = await deriveTombstoneIdentity(tenantId);
    const res = await this.readVerifiedTombstone(key, tenantIdHash);
    if (res.state === "absent") return false;
    if (res.state === "corrupt") return this.emitTombstoneFailClosed(tenantIdHash);
    return this.nowMs() < res.expiresAtMs;
  }

  /**
   * {@link isTenantErased} keyed by the tenant hash (F19): the runner purge Workflow holds only
   * the hash, and reads the same `${TOMBSTONE_PREFIX}<hash>.tombstone` record with the same
   * fail-closed rules (corrupt counts as erased).
   */
  async isTenantErasedByHash(tenantIdHash: string): Promise<boolean> {
    const res = await this.readVerifiedTombstone(buildTombstoneKeyForHash(tenantIdHash), tenantIdHash);
    if (res.state === "absent") return false;
    if (res.state === "corrupt") return this.emitTombstoneFailClosed(tenantIdHash);
    return this.nowMs() < res.expiresAtMs;
  }

  /**
   * Writes the runner purge receipt (ADR-352 A10). A receipt belongs to the erasure cycle its
   * `lastAt` (the start of the last purge attempt) falls in; the tombstone's `erasedAtIso` starts
   * the current one.
   *
   * - Within one cycle `firstAt` is the earliest one, and `runner-acknowledged` is never replaced
   *   by `runner-unacknowledged`.
   * - A purge that started before the current erase never replaces a receipt of the current cycle.
   * - An acknowledgement of a purge that started before the current erase says nothing about that
   *   erase, so a new receipt from it says `runner-unacknowledged`.
   * - Without a readable cycle start, or over an unreadable receipt, the new write wins: losing an
   *   acknowledgement is safe, hiding an unacknowledged erase is not.
   *
   * The condition covers the receipt only. An erase that lands between the tombstone read and the
   * put can leave an acknowledgement older than itself, so a reader compares `lastAt` with the
   * tombstone's `erasedAtIso`.
   *
   * @returns The receipt as stored, which may be the earlier one.
   * @throws When another instance wrote the receipt between the read and the put (after emitting
   *   `runner_purge_receipt_conflict`), or when R2 fails. The caller's Workflow step retries (platform
   *   default: 5 times) and reads again.
   */
  async writeRunnerPurgeReceipt(input: {
    readonly tenantIdHash: string;
    readonly result: RunnerPurgeReceipt["result"];
    readonly attempts: number;
    readonly firstAtIso: string;
    readonly lastAtIso: string;
  }): Promise<RunnerPurgeReceipt> {
    const { tenantIdHash } = input;
    const key = buildRunnerPurgeReceiptKey(tenantIdHash);
    const obj = await this.bucket.get(key);
    const prior = obj === null ? null : parseRunnerPurgeReceipt(await obj.text(), tenantIdHash);
    const tombstone = await this.readVerifiedTombstone(buildTombstoneKeyForHash(tenantIdHash), tenantIdHash);
    const cycleStartMs = tombstone.state === "valid" ? tombstone.erasedAtMs : undefined;
    const beforeCycle = cycleStartMs !== undefined && Date.parse(input.lastAtIso) < cycleStartMs;
    const result = beforeCycle ? "runner-unacknowledged" : input.result;
    const sameCycle = prior !== null && cycleStartMs !== undefined && cycleStartMs <= Date.parse(prior.lastAt);
    const losesAck = prior?.result === "runner-acknowledged" && result === "runner-unacknowledged";
    if (sameCycle && (beforeCycle || losesAck)) {
      return prior;
    }
    const keepsFirstAt = sameCycle && Date.parse(prior.firstAt) < Date.parse(input.firstAtIso);
    const receipt: RunnerPurgeReceipt = {
      tenantIdHash,
      result,
      attempts: input.attempts,
      firstAt: keepsFirstAt ? prior.firstAt : input.firstAtIso,
      lastAt: input.lastAtIso,
    };
    if (!(await this.bucket.putIfUnchanged(key, JSON.stringify(receipt), obj?.etag ?? null))) {
      this.telemetry?.emit({
        event: "runner_purge_receipt_conflict",
        level: "warning",
        reason: "runner_purge_receipt_conflict",
        surface: "runner_purge",
        extra: { tenantIdHash, mode: obj === null ? "create" : "replace" },
      });
      throw new Error("runner purge receipt changed during the write");
    }
    return receipt;
  }

  /**
   * Best-effort compensating delete for a deterministic artifact key (used by
   * queue retries on erased tenants after a Dekker post-put delete failure).
   */
  async deleteDeterministicArtifact(input: {
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly artifactId: string;
    readonly retentionClass: ArtifactRetentionClass;
  }): Promise<void> {
    const key = buildArtifactKey(
      input.retentionClass,
      input.tenantId,
      input.projectId,
      input.runId,
      input.artifactId,
    );
    await this.bucket.delete(key);
  }

  async writeArtifact(input: {
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly artifactId: string;
    readonly retentionClass: ArtifactRetentionClass;
    readonly rawContent: string;
    readonly redacted?: boolean;
  }): Promise<ArtifactManifest> {
    const tenantId = assertSegmentId(input.tenantId, "tenantId");
    const projectId = assertSegmentId(input.projectId, "projectId");
    const runId = assertSegmentId(input.runId, "runId");
    const artifactId = assertSegmentId(input.artifactId, "artifactId");

    if (input.redacted === false) {
      this.telemetry?.emit({
        event: "redaction_refusal",
        level: "error",
        reason: "unredacted_artifact_refused",
        surface: "r2_artifact_store",
        tenantId,
      });
      throw new GuardRefusalError(
        "unredacted_artifact_refused",
        422,
        "Refusing unredacted artifact write (redacted: false)",
      );
    }

    if (await this.isTenantErased(tenantId)) {
      throw new GuardRefusalError(
        "tenant_erased",
        409,
        "Refusing artifact write for Art. 17 erased tenant",
        { tenantId },
      );
    }

    const redaction = redactAndAssertArtifactPayload(
      input.rawContent,
      this.telemetry !== undefined ? { telemetry: this.telemetry } : {},
    );
    const key = buildArtifactKey(input.retentionClass, tenantId, projectId, runId, artifactId);
    const createdAtIso = new Date(this.nowMs()).toISOString();
    const payload = JSON.stringify({
      tenantId,
      projectId,
      runId,
      artifactId,
      retentionClass: input.retentionClass,
      redacted: true,
      redactionCount: redaction.redactionCount,
      createdAtIso,
      content: redaction.sanitized,
    });
    const sha256Hex = await sha256HexString(payload);
    const stored = await this.bucket.put(key, payload);

    // Dekker post-put tombstone re-check: closes concurrent Art. 17 purge vs in-flight put race.
    if (await this.isTenantErased(tenantId)) {
      await this.bucket.delete(key);
      throw new GuardRefusalError(
        "tenant_erased",
        409,
        "Refusing artifact write: tenant erasure raced with R2 put (cleaned up)",
        { tenantId },
      );
    }

    return {
      key: stored.key,
      retentionClass: input.retentionClass,
      tenantId,
      projectId,
      runId,
      artifactId,
      sha256Hex,
      sizeBytes: stored.size,
      redacted: true,
      createdAtIso,
    };
  }

  async readArtifact(tenantId: string, key: string): Promise<string | null> {
    const cleanTenant = assertSegmentId(tenantId, "tenantId");
    if (CONTROL_OR_SEP_RE.test(key) || !R2_ARTIFACT_KEY_RE.test(key)) {
      throw new GuardRefusalError("invalid_segment_id", 400, "Invalid artifact key");
    }
    const parts = key.split("/");
    if (parts[2] !== cleanTenant) {
      throw new GuardRefusalError(
        "cross_tenant_read_refused",
        403,
        "Artifact key does not belong to requesting tenant",
      );
    }
    if (await this.isTenantErased(cleanTenant)) {
      throw new GuardRefusalError(
        "tenant_erased",
        409,
        "Refusing artifact read for Art. 17 erased tenant",
        { tenantId: cleanTenant },
      );
    }
    const obj = await this.bucket.get(key);
    return obj === null ? null : obj.text();
  }

  private async sweepRetentionClass(
    cls: ArtifactRetentionClass,
    cleanTenant: string,
    tenantIdHash: string,
    maxPages: number,
  ): Promise<{ readonly deleted: number; readonly pages: number; readonly budgetExhausted: boolean }> {
    const prefix = `v1/${cls}/${cleanTenant}/`;
    let deleted = 0;
    let pages = 0;
    let cursor: string | undefined;

    for (;;) {
      if (pages >= maxPages) {
        return { deleted, pages, budgetExhausted: true };
      }
      const page = await this.bucket.list({
        prefix,
        limit: R2_MAX_BATCH_SIZE,
        ...(cursor !== undefined ? { cursor } : {}),
      });
      pages += 1;

      if (page.objects.length > 0) {
        const keys = page.objects.map((o) => o.key);
        for (let i = 0; i < keys.length; i += R2_MAX_BATCH_SIZE) {
          const chunk = keys.slice(i, i + R2_MAX_BATCH_SIZE);
          await this.bucket.delete(chunk);
          deleted += chunk.length;
        }
      }

      if (!page.truncated) {
        break;
      }
      if (page.cursor === undefined || page.cursor === cursor) {
        throw new Error(
          `R2 list() returned truncated=true with missing or stalled cursor for class=${cls} tenantIdHash=${tenantIdHash}`,
        );
      }
      cursor = page.cursor;
    }

    return { deleted, pages, budgetExhausted: false };
  }

  /**
   * Installs a pseudonymous 30-day SHA-256 tombstone for `tenantId` (preserving any
   * existing valid, unexpired tombstone so idempotent retries never reset the 30-day
   * ceiling) and cleans up any legacy pre-EC-4 raw-tenantId tombstone key.
   */
  async installTenantTombstone(
    tenantId: string,
  ): Promise<{ readonly cleanTenant: string; readonly tombstoneExpiresAtIso: string; readonly tenantIdHash: string }> {
    const { cleanTenant, key: tombstoneKey, tenantIdHash } = await deriveTombstoneIdentity(tenantId);
    const now = this.nowMs();

    // Preserve any existing valid, unexpired tombstone so idempotent retries do NOT reset
    // the original erasedAtIso or R2's 30-day erased-tenants-30d Age timer.
    const existing = await this.readVerifiedTombstone(tombstoneKey, tenantIdHash);
    let tombstoneExpiresAtIso: string;
    if (existing.state === "valid" && now < existing.expiresAtMs) {
      tombstoneExpiresAtIso = existing.expiresAtIso;
    } else {
      const erasedAtIso = new Date(now).toISOString();
      tombstoneExpiresAtIso = new Date(now + ERASED_TENANT_TOMBSTONE_TTL_MS).toISOString();
      await this.bucket.put(
        tombstoneKey,
        JSON.stringify({ tenantIdHash, erasedAtIso, expiresAtIso: tombstoneExpiresAtIso }),
      );
    }

    // Best-effort cleanup of any legacy pre-EC-4 raw-tenantId tombstone key.
    await this.bucket.delete(`${TOMBSTONE_PREFIX}${cleanTenant}.tombstone`);

    return { cleanTenant, tombstoneExpiresAtIso, tenantIdHash };
  }

  /**
   * GDPR Art. 17 tenant erasure: installs a pseudonymous 30-day tombstone FIRST
   * (preserving any existing valid, unexpired tombstone so retries never reset
   * the Art. 5(1)(e) 30-day ceiling), removes any legacy raw-tenantId tombstone,
   * sweeps EVERY retention class using a mandatory trailing `/` prefix within a
   * bounded per-invocation R2 page budget (returning `verifiedEmpty: false` for
   * idempotent `503 art17_purge_incomplete` continuation instead of risking
   * Cloudflare Workers' 1,000-subrequest crash), and emits error telemetry if
   * post-purge verification still observes residual keys.
   */
  async purgeTenantArtifacts(
    tenantId: string,
    options: TenantPurgeOptions = {},
  ): Promise<TenantPurgeResult> {
    const maxPages = options.maxPages ?? PURGE_DEFAULT_MAX_PAGES;
    if (!Number.isSafeInteger(maxPages) || maxPages < 1) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "maxPages must be a positive integer", {
        field: "maxPages",
      });
    }

    let cleanTenant: string;
    let tombstoneExpiresAtIso: string;
    let tenantIdHash: string;
    if (
      options.skipTombstoneInstall === true &&
      options.existingTombstoneExpiresAtIso !== undefined
    ) {
      cleanTenant = assertSegmentId(tenantId, "tenantId");
      tombstoneExpiresAtIso = options.existingTombstoneExpiresAtIso;
      tenantIdHash = await contractTenantIdHash(cleanTenant);
    } else {
      const installed = await this.installTenantTombstone(tenantId);
      cleanTenant = installed.cleanTenant;
      tombstoneExpiresAtIso = installed.tombstoneExpiresAtIso;
      tenantIdHash = installed.tenantIdHash;
    }

    let deletedCount = 0;
    let pagesScanned = 0;
    let budgetExhausted = false;

    for (const cls of ALL_RETENTION_CLASSES) {
      const remainingPages = maxPages - pagesScanned;
      if (remainingPages <= 0) {
        budgetExhausted = true;
        break;
      }
      const res = await this.sweepRetentionClass(cls, cleanTenant, tenantIdHash, remainingPages);
      deletedCount += res.deleted;
      pagesScanned += res.pages;
      if (res.budgetExhausted) {
        budgetExhausted = true;
        break;
      }
    }

    // Post-purge verification across all retention classes with one bounded re-sweep.
    let verifiedEmpty = !budgetExhausted;
    if (verifiedEmpty) {
      for (const cls of ALL_RETENTION_CLASSES) {
        const prefix = `v1/${cls}/${cleanTenant}/`;
        const check = await this.bucket.list({ prefix, limit: 1 });
        if (check.objects.length > 0) {
          const remainingPages = maxPages - pagesScanned;
          if (remainingPages <= 0) {
            verifiedEmpty = false;
            break;
          }
          const resweep = await this.sweepRetentionClass(cls, cleanTenant, tenantIdHash, remainingPages);
          deletedCount += resweep.deleted;
          pagesScanned += resweep.pages;
          if (resweep.budgetExhausted) {
            verifiedEmpty = false;
            break;
          }
          const recheck = await this.bucket.list({ prefix, limit: 1 });
          if (recheck.objects.length > 0) {
            verifiedEmpty = false;
          }
        }
      }
    }

    if (!verifiedEmpty) {
      this.telemetry?.emit({
        event: "art17_purge_incomplete",
        level: "error",
        reason: "art17_purge_incomplete",
        surface: "r2_artifact_store",
        extra: { tenantIdHash, deletedCount, pagesScanned },
      });
    }

    return { deletedCount, pagesScanned, verifiedEmpty, tombstoneExpiresAtIso };
  }

  /**
   * GDPR Art. 15 DSAR metadata-only manifest export with stateless cursor pagination
   * (`v1:<classIdx>[:<r2Cursor>]`) across alphabetical retention classes.
   *
   * Never returns raw artifact bodies, never includes tombstone objects, verifies
   * cross-tenant key ownership before any truncation or return, and ALWAYS scans
   * R2 even when `erased: true` so surviving objects after an incomplete `503`
   * purge are truthfully surfaced rather than silently hidden. Performs a Dekker
   * pre- and post-scan `isTenantErased()` check to eliminate concurrent race lies.
   */
  async exportTenantManifest(
    tenantId: string,
    options: TenantManifestExportOptions = {},
  ): Promise<TenantManifestExport> {
    const { cleanTenant, tenantIdHash } = await deriveTombstoneIdentity(tenantId);

    let maxItems = EXPORT_MANIFEST_DEFAULT_MAX_ITEMS;
    if (options.maxItems !== undefined) {
      if (
        typeof options.maxItems !== "number" ||
        !Number.isSafeInteger(options.maxItems) ||
        options.maxItems < 1 ||
        options.maxItems > EXPORT_MANIFEST_HARD_MAX_ITEMS
      ) {
        throw new GuardRefusalError(
          "invalid_envelope_value",
          400,
          `maxItems must be an integer between 1 and ${EXPORT_MANIFEST_HARD_MAX_ITEMS}`,
          { field: "maxItems" },
        );
      }
      maxItems = options.maxItems;
    }

    let startClassIdx = 0;
    let startR2Cursor: string | undefined;
    if (options.cursor !== undefined) {
      if (
        typeof options.cursor !== "string" ||
        options.cursor.length === 0 ||
        options.cursor.length > EXPORT_CURSOR_MAX_LEN ||
        CONTROL_OR_SEP_RE.test(options.cursor)
      ) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid export manifest cursor", {
          field: "cursor",
        });
      }
      const match = EXPORT_CURSOR_RE.exec(options.cursor);
      if (match === null) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Malformed export manifest cursor", {
          field: "cursor",
        });
      }
      startClassIdx = Number.parseInt(match[1] ?? "-1", 10);
      if (
        !Number.isSafeInteger(startClassIdx) ||
        startClassIdx < 0 ||
        startClassIdx >= ALL_RETENTION_CLASSES.length
      ) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Out-of-range export manifest cursor", {
          field: "cursor",
        });
      }
      if (match[2] !== undefined) {
        startR2Cursor = match[2];
      }
    }

    const erasedBefore = await this.isTenantErased(cleanTenant);

    const artifacts: TenantManifestArtifactEntry[] = [];
    let truncated = false;
    let nextCursor: string | undefined;
    let listCalls = 0;

    for (let classIdx = startClassIdx; classIdx < ALL_RETENTION_CLASSES.length; classIdx += 1) {
      const cls = ALL_RETENTION_CLASSES[classIdx];
      if (cls === undefined) continue;
      const prefix = `v1/${cls}/${cleanTenant}/`;
      let r2Cursor = classIdx === startClassIdx ? startR2Cursor : undefined;

      for (;;) {
        const remaining = maxItems - artifacts.length;
        if (remaining <= 0) break;

        if (listCalls >= EXPORT_MAX_LIST_CALLS) {
          truncated = true;
          nextCursor = r2Cursor !== undefined ? `v1:${classIdx}:${r2Cursor}` : `v1:${classIdx}`;
          break;
        }
        listCalls += 1;

        const pageLimit = Math.min(R2_MAX_BATCH_SIZE, remaining);
        const page = await this.bucket.list({
          prefix,
          limit: pageLimit,
          ...(r2Cursor !== undefined ? { cursor: r2Cursor } : {}),
        });

        if (page.objects.length > pageLimit) {
          throw new Error(
            `R2 list() exceeded requested limit=${pageLimit} for class=${cls} tenantIdHash=${tenantIdHash}`,
          );
        }

        for (const obj of page.objects) {
          const parsed = this.assertCanonicalTenantKey(obj.key, cls, cleanTenant, tenantIdHash);
          artifacts.push({
            key: obj.key,
            retentionClass: cls,
            projectId: parsed.projectId,
            runId: parsed.runId,
            artifactId: parsed.artifactId,
            sizeBytes: obj.size,
            uploadedAtIso: obj.uploaded.toISOString(),
          });
          if (artifacts.length >= maxItems) {
            break;
          }
        }

        if (artifacts.length >= maxItems) {
          if (page.truncated) {
            if (page.cursor === undefined || page.cursor === r2Cursor) {
              throw new Error(
                `R2 list() returned truncated=true with missing or stalled cursor for class=${cls} tenantIdHash=${tenantIdHash}`,
              );
            }
            truncated = true;
            nextCursor = `v1:${classIdx}:${page.cursor}`;
            break;
          }

          // Peek subsequent retention classes (limit: 1) so truncated=true iff >=1 more artifact exists.
          for (let nextIdx = classIdx + 1; nextIdx < ALL_RETENTION_CLASSES.length; nextIdx += 1) {
            const nextCls = ALL_RETENTION_CLASSES[nextIdx];
            if (nextCls === undefined) continue;
            listCalls += 1;
            const peek = await this.bucket.list({
              prefix: `v1/${nextCls}/${cleanTenant}/`,
              limit: 1,
            });
            if (peek.objects.length > 0) {
              const peekObj = peek.objects[0];
              if (peekObj !== undefined) {
                this.assertCanonicalTenantKey(peekObj.key, nextCls, cleanTenant, tenantIdHash);
              }
              truncated = true;
              nextCursor = `v1:${nextIdx}`;
              break;
            }
          }
          break;
        }

        if (!page.truncated) {
          break;
        }
        if (page.cursor === undefined || page.cursor === r2Cursor) {
          throw new Error(
            `R2 list() returned truncated=true with missing or stalled cursor for class=${cls} tenantIdHash=${tenantIdHash}`,
          );
        }
        r2Cursor = page.cursor;
      }

      if (artifacts.length >= maxItems || truncated) {
        break;
      }
    }

    const erasedAfter = erasedBefore ? true : await this.isTenantErased(cleanTenant);

    if (truncated && nextCursor !== undefined) {
      return {
        schemaVersion: "1.0",
        tenantId: cleanTenant,
        erased: erasedAfter,
        artifacts,
        truncated: true,
        nextCursor,
      };
    }

    return {
      schemaVersion: "1.0",
      tenantId: cleanTenant,
      erased: erasedAfter,
      artifacts,
      truncated: false,
    };
  }
}

/**
 * EU-jurisdiction Cloudflare Queues implementation of provider-agnostic `CompoundingQueue`.
 */
export class CloudflareCompoundingQueue implements CompoundingQueue {
  private readonly queue: QueueBindingPort<CompoundingMessage>;
  private readonly telemetry: TelemetrySink | undefined;

  constructor(queue: QueueBindingPort<CompoundingMessage>, telemetry?: TelemetrySink) {
    if (queue.jurisdiction !== "eu") {
      throw new GuardRefusalError(
        "non_eu_jurisdiction_refused",
        403,
        `CloudflareCompoundingQueue: queue jurisdiction must be "eu" (got ${queue.jurisdiction})`,
      );
    }
    this.queue = queue;
    this.telemetry = telemetry;
  }

  async enqueue(message: CompoundingMessage): Promise<{ readonly bytes: number }> {
    const cleanEnvelope = assertMinimalOrchestratorPayload(
      message.envelope,
      "queue",
      this.telemetry,
    );
    const cleanMsg: CompoundingMessage = {
      kind: message.kind,
      envelope: cleanEnvelope,
    };
    const bytes = UTF8_ENCODER.encode(JSON.stringify(cleanMsg)).byteLength;
    if (bytes > MAX_ORCHESTRATOR_ENVELOPE_BYTES) {
      throw new GuardRefusalError(
        "envelope_too_large",
        413,
        `Queue message exceeds ${MAX_ORCHESTRATOR_ENVELOPE_BYTES} byte cap`,
        { bytes },
      );
    }
    await this.queue.send(cleanMsg);
    return { bytes };
  }
}

export interface CompoundingBatchDeps {
  readonly artifactStore: ArtifactStore;
  readonly telemetry: TelemetrySink;
  readonly monthlyBudgetRemainingUsd: number;
  readonly synthesize: (envelope: MinimalOrchestratorEnvelope) => Promise<string>;
}

/**
 * EU queue consumer implementing:
 * - runtime body shape & exhaustive message-kind validation
 * - erased-tenant tombstone drop (`msg.ack()` with zero writes / zero LLM calls, never retried)
 * - `$0` deterministic novelty gate (skips LLM when `!novel && !escalated`)
 * - monthly compounding budget graceful degrade to batch
 * - `forensics_batch` deterministic evidence aggregation (zero LLM calls)
 * - per-message `ack()` / `retry()` isolation
 */
export async function processCompoundingBatch(
  batch: QueueBatchPort<CompoundingMessage>,
  deps: CompoundingBatchDeps,
): Promise<{ readonly acked: number; readonly retried: number; readonly skippedNovelty: number }> {
  let acked = 0;
  let retried = 0;
  let skippedNovelty = 0;

  for (const msg of batch.messages) {
    try {
      const body: unknown = msg.body;
      if (!isRecord(body)) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Queue message body must be an object");
      }
      const kind = body["kind"];
      if (kind !== "compound_event" && kind !== "forensics_batch") {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Unknown queue message kind");
      }

      const cleanEnvelope = assertMinimalOrchestratorPayload(
        body["envelope"],
        "queue",
        deps.telemetry,
      );

      switch (kind) {
        case "forensics_batch": {
          // Single tombstone check happens inside writeArtifact (Dekker pre+post check);
          // tenant_erased is caught below and acked cleanly without retry.
          await deps.artifactStore.writeArtifact({
            tenantId: cleanEnvelope.tenantId,
            projectId: cleanEnvelope.projectId,
            runId: cleanEnvelope.runId,
            artifactId: `forensics-${msg.id}`,
            retentionClass: "structured-evidence",
            rawContent: JSON.stringify({
              kind: "forensics_batch",
              runId: cleanEnvelope.runId,
              retryCount: cleanEnvelope.retryCount ?? 0,
            }),
          });
          msg.ack();
          acked += 1;
          break;
        }

        case "compound_event": {
          // Deterministic $0 novelty gate first so non-novel runs skip R2 tombstone lookups.
          const warrantsSynthesis = cleanEnvelope.novel === true || cleanEnvelope.escalated === true;
          if (!warrantsSynthesis) {
            skippedNovelty += 1;
            msg.ack();
            acked += 1;
            break;
          }

          // Pre-synthesis tombstone check prevents unnecessary LLM synthesis for erased tenants.
          if (await deps.artifactStore.isTenantErased(cleanEnvelope.tenantId)) {
            const tenantIdHash = await contractTenantIdHash(cleanEnvelope.tenantId);
            if (msg.attempts > 1 && deps.artifactStore instanceof CloudflareR2ArtifactStore) {
              try {
                await deps.artifactStore.deleteDeterministicArtifact({
                  tenantId: cleanEnvelope.tenantId,
                  projectId: cleanEnvelope.projectId,
                  runId: cleanEnvelope.runId,
                  artifactId: `compound-${msg.id}`,
                  retentionClass: "structured-evidence",
                });
              } catch {
                deps.telemetry.emit({
                  event: "art17_purge_incomplete",
                  level: "error",
                  reason: "art17_orphan_cleanup_failed",
                  surface: "compounding_queue",
                  extra: { tenantIdHash, kind: "compound_event", attempts: msg.attempts },
                });
              }
            }
            deps.telemetry.emit({
              event: "compounding_suppressed_erased_tenant",
              level: "info",
              reason: "tenant_erased",
              surface: "compounding_queue",
              extra: { tenantIdHash, kind: "compound_event", attempts: msg.attempts },
            });
            msg.ack();
            acked += 1;
            break;
          }

          // Monthly compounding budget cap degrades gracefully without failing the run.
          if (deps.monthlyBudgetRemainingUsd <= 0) {
            deps.telemetry.emit({
              event: "compounding_budget_degraded",
              level: "warning",
              tenantId: cleanEnvelope.tenantId,
              runId: cleanEnvelope.runId,
            });
            msg.ack();
            acked += 1;
            break;
          }

          const synthesis = await deps.synthesize(cleanEnvelope);
          await deps.artifactStore.writeArtifact({
            tenantId: cleanEnvelope.tenantId,
            projectId: cleanEnvelope.projectId,
            runId: cleanEnvelope.runId,
            artifactId: `compound-${msg.id}`,
            retentionClass: "structured-evidence",
            rawContent: synthesis,
          });
          msg.ack();
          acked += 1;
          break;
        }

        default: {
          const _exhaustive: never = kind;
          throw new Error(`Unhandled compounding message kind: ${String(_exhaustive)}`);
        }
      }
    } catch (err) {
      if (err instanceof GuardRefusalError && err.reason === "tenant_erased") {
        // Art. 17 erased tenants must be dropped permanently, never retried into DLQ.
        // On retries (attempts > 1), issue a compensating delete of the deterministic key
        // in case a prior attempt's Dekker post-put delete failed or evicted.
        if (isRecord(msg.body) && isRecord(msg.body["envelope"])) {
          const envObj = msg.body["envelope"];
          const rawTenant = envObj["tenantId"];
          const rawProject = envObj["projectId"];
          const rawRun = envObj["runId"];
          const rawKind = msg.body["kind"];
          if (typeof rawTenant === "string" && SEGMENT_ID_RE.test(rawTenant)) {
            const tenantIdHash = await contractTenantIdHash(rawTenant);
            if (
              msg.attempts > 1 &&
              deps.artifactStore instanceof CloudflareR2ArtifactStore &&
              typeof rawProject === "string" &&
              typeof rawRun === "string" &&
              (rawKind === "forensics_batch" || rawKind === "compound_event")
            ) {
              try {
                await deps.artifactStore.deleteDeterministicArtifact({
                  tenantId: rawTenant,
                  projectId: rawProject,
                  runId: rawRun,
                  artifactId: rawKind === "forensics_batch" ? `forensics-${msg.id}` : `compound-${msg.id}`,
                  retentionClass: "structured-evidence",
                });
              } catch {
                deps.telemetry.emit({
                  event: "art17_purge_incomplete",
                  level: "error",
                  reason: "art17_orphan_cleanup_failed",
                  surface: "compounding_queue",
                  extra: { tenantIdHash, kind: rawKind, attempts: msg.attempts },
                });
              }
            }
            deps.telemetry.emit({
              event: "compounding_suppressed_erased_tenant",
              level: "info",
              reason: "tenant_erased",
              surface: "compounding_queue",
              extra: {
                tenantIdHash,
                kind: typeof rawKind === "string" ? rawKind : "unknown",
                attempts: msg.attempts,
              },
            });
          }
        }
        msg.ack();
        acked += 1;
        continue;
      }
      deps.telemetry.emit({
        event: "compounding_message_retry",
        level: "warning",
        reason: err instanceof GuardRefusalError ? err.reason : "consumer_error",
      });
      msg.retry({ delaySeconds: 30 * msg.attempts });
      retried += 1;
    }
  }

  return { acked, retried, skippedNovelty };
}
