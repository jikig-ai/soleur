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
} from "./contracts.ts";

export interface R2ObjectPort {
  readonly key: string;
  readonly size: number;
  readonly uploaded: Date;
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

const ALL_RETENTION_CLASSES: ReadonlyArray<ArtifactRetentionClass> = [
  "forensic-transcripts",
  "structured-evidence",
  "stage-manifests",
];

const TOMBSTONE_PREFIX = "v1/erased-tenants/";
const R2_MAX_BATCH_SIZE = 1000;
const MAX_PEM_BLOCK_LEN = 16_384;
const PEM_BEGIN_MARKER = "-----BEGIN ";
const PEM_PRIVATE_SUFFIX = "PRIVATE KEY-----";
const PEM_END_MARKER = "-----END ";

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

async function sha256HexString(input: string): Promise<string> {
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

  private tombstoneKey(tenantId: string): string {
    const t = assertSegmentId(tenantId, "tenantId");
    return `${TOMBSTONE_PREFIX}${t}.tombstone`;
  }

  async isTenantErased(tenantId: string): Promise<boolean> {
    const obj = await this.bucket.get(this.tombstoneKey(tenantId));
    return obj !== null;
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
    prefix: string,
  ): Promise<{ readonly deleted: number; readonly pages: number }> {
    let deleted = 0;
    let pages = 0;
    let cursor: string | undefined;

    for (;;) {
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
      if (page.cursor === undefined) {
        throw new Error(`R2 list() returned truncated=true without cursor for prefix ${prefix}`);
      }
      cursor = page.cursor;
    }

    return { deleted, pages };
  }

  /**
   * GDPR Art. 17 tenant erasure: installs an erased-tenant tombstone FIRST (blocking
   * concurrent/in-flight queue resurrection), sweeps EVERY retention class using a
   * mandatory trailing `/` prefix (`v1/${cls}/${tenantId}/`) across all cursor pages,
   * runs a bounded re-sweep if residual objects are observed, and emits error telemetry
   * if post-purge verification still finds residual keys.
   */
  async purgeTenantArtifacts(tenantId: string): Promise<{
    readonly deletedCount: number;
    readonly pagesScanned: number;
    readonly verifiedEmpty: boolean;
  }> {
    const cleanTenant = assertSegmentId(tenantId, "tenantId");

    // Install tombstone first so concurrent queue consumers & Dekker write checks drop immediately.
    await this.bucket.put(
      this.tombstoneKey(cleanTenant),
      JSON.stringify({ tenantId: cleanTenant, erasedAtIso: new Date(this.nowMs()).toISOString() }),
    );

    let deletedCount = 0;
    let pagesScanned = 0;

    for (const cls of ALL_RETENTION_CLASSES) {
      const res = await this.sweepRetentionClass(`v1/${cls}/${cleanTenant}/`);
      deletedCount += res.deleted;
      pagesScanned += res.pages;
    }

    // Post-purge verification across all retention classes with one bounded re-sweep.
    let verifiedEmpty = true;
    for (const cls of ALL_RETENTION_CLASSES) {
      const prefix = `v1/${cls}/${cleanTenant}/`;
      const check = await this.bucket.list({ prefix, limit: 1 });
      if (check.objects.length > 0) {
        const resweep = await this.sweepRetentionClass(prefix);
        deletedCount += resweep.deleted;
        pagesScanned += resweep.pages;
        const recheck = await this.bucket.list({ prefix, limit: 1 });
        if (recheck.objects.length > 0) {
          verifiedEmpty = false;
        }
      }
    }

    if (!verifiedEmpty) {
      this.telemetry?.emit({
        event: "art17_purge_incomplete",
        level: "error",
        reason: "art17_purge_incomplete",
        surface: "r2_artifact_store",
        tenantId: cleanTenant,
        extra: { deletedCount, pagesScanned },
      });
    }

    return { deletedCount, pagesScanned, verifiedEmpty };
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
          // Pre-synthesis tombstone check prevents unnecessary LLM synthesis for erased tenants.
          if (await deps.artifactStore.isTenantErased(cleanEnvelope.tenantId)) {
            msg.ack();
            acked += 1;
            break;
          }

          // Deterministic $0 novelty gate
          const warrantsSynthesis = cleanEnvelope.novel === true || cleanEnvelope.escalated === true;
          if (!warrantsSynthesis) {
            skippedNovelty += 1;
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
