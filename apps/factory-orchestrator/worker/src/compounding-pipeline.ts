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
  assertMinimalOrchestratorPayload,
  assertSegmentId,
  containsEmailAddress,
  detectSensitivePatternClass,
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
  const t = assertSegmentId(tenantId, "tenantId");
  const p = assertSegmentId(projectId, "projectId");
  const r = assertSegmentId(runId, "runId");
  const a = assertSegmentId(artifactId, "artifactId");
  return `v1/${retentionClass}/${t}/${p}/${r}/${a}.json`;
}

function bytesToHex(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.length; i += 1) {
    const b = bytes[i];
    if (b !== undefined) out += b.toString(16).padStart(2, "0");
  }
  return out;
}

async function sha256HexString(input: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(input));
  return bytesToHex(new Uint8Array(digest));
}

/**
 * Linear-time email redactor (zero backtracking regexes) replacing every valid
 * email token with `[REDACTED:email_address]`.
 */
function redactEmailsLinear(input: string): { readonly text: string; readonly count: number } {
  if (!containsEmailAddress(input)) {
    return { text: input, count: 0 };
  }
  let out = "";
  let pos = 0;
  let count = 0;
  let at = input.indexOf("@", pos);

  while (at !== -1) {
    let left = at - 1;
    while (left >= pos && isEmailLocalChar(input.charCodeAt(left))) {
      left -= 1;
    }
    const localStart = left + 1;
    const localLen = at - localStart;

    let right = at + 1;
    let dotSeen = false;
    let labelLen = 0;
    let validDomain = true;
    while (right < input.length && isEmailDomainChar(input.charCodeAt(right))) {
      const ch = input.charCodeAt(right);
      if (ch === 46) {
        if (labelLen === 0) {
          validDomain = false;
          break;
        }
        dotSeen = true;
        labelLen = 0;
      } else {
        labelLen += 1;
      }
      right += 1;
    }

    if (localLen >= 1 && localLen <= 64 && validDomain && dotSeen && labelLen >= 2 && labelLen <= 24) {
      out += input.slice(pos, localStart);
      out += "[REDACTED:email_address]";
      count += 1;
      pos = right;
      at = input.indexOf("@", pos);
    } else {
      at = input.indexOf("@", at + 1);
    }
  }
  out += input.slice(pos);
  return { text: out, count };
}

function isEmailLocalChar(code: number): boolean {
  return (
    (code >= 48 && code <= 57) ||
    (code >= 65 && code <= 90) ||
    (code >= 97 && code <= 122) ||
    code === 46 ||
    code === 95 ||
    code === 37 ||
    code === 43 ||
    code === 45
  );
}

function isEmailDomainChar(code: number): boolean {
  return (
    (code >= 48 && code <= 57) ||
    (code >= 65 && code <= 90) ||
    (code >= 97 && code <= 122) ||
    code === 46 ||
    code === 45
  );
}

const REDACTION_RULES: ReadonlyArray<{
  readonly kind: string;
  readonly re: RegExp;
}> = [
  { kind: "pem_private_key", re: /-----BEGIN [A-Z0-9 ]{0,32}PRIVATE KEY-----[\s\S]{0,8192}?-----END [A-Z0-9 ]{0,32}PRIVATE KEY-----/g },
  { kind: "pem_private_key", re: /-----BEGIN [A-Z0-9 ]{0,32}PRIVATE KEY-----/g },
  { kind: "anthropic_key", re: /\bsk-ant-[A-Za-z0-9_-]{12,}/g },
  { kind: "openai_key", re: /\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{20,}/g },
  { kind: "github_token", re: /\b(?:ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_.-]{16,}/g },
  { kind: "aws_access_key", re: /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/g },
  { kind: "stripe_key", re: /\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}/g },
  { kind: "doppler_token", re: /\bdp\.(?:st|pt|ct|sa)\.[A-Za-z0-9_.-]{16,}/g },
  { kind: "supabase_token", re: /\bsbp_[A-Za-z0-9]{20,}/g },
  { kind: "age_secret_key", re: /\bAGE-SECRET-KEY-1[0-9A-Z]{20,}/g },
  { kind: "jwt_token", re: /\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/g },
  { kind: "auth_header", re: /\b(?:Authorization|Cookie|Set-Cookie|X-Api-Key|CF-Access-Client-Secret)\s*:\s*(?:Bearer\s+)?\S+/gi },
  { kind: "auth_header", re: /\bBearer\s+[A-Za-z0-9._~+/=-]{16,}/g },
  { kind: "credentialed_url", re: /\bhttps?:\/\/[^/\s:@]{1,64}:[^/\s@]{1,128}@[^\s/]+/gi },
  // IPv6 strictly before IPv4
  { kind: "ipv6_address", re: /\b(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}\b/g },
  { kind: "ipv4_address", re: /\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b/g },
];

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
  const sizeBytes = new TextEncoder().encode(rawContent).byteLength;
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

  for (const rule of REDACTION_RULES) {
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

  // Strip control characters except tab/LF/CR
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
      throw new Error(`CloudflareR2ArtifactStore: bucket jurisdiction must be "eu" (got ${bucket.jurisdiction})`);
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
    if (CONTROL_OR_SEP_RE.test(key)) {
      throw new GuardRefusalError("invalid_segment_id", 400, "Invalid artifact key");
    }
    // Enforce tenant segment isolation: v1/<retentionClass>/<tenantId>/...
    const parts = key.split("/");
    if (parts.length !== 6 || parts[0] !== "v1" || parts[2] !== cleanTenant) {
      throw new GuardRefusalError(
        "cross_tenant_read_refused",
        403,
        "Artifact key does not belong to requesting tenant",
      );
    }
    const obj = await this.bucket.get(key);
    return obj === null ? null : obj.text();
  }

  /**
   * GDPR Art. 17 tenant erasure: installs an erased-tenant tombstone FIRST (blocking
   * concurrent/in-flight queue resurrection), sweeps EVERY retention class using a
   * mandatory trailing `/` prefix (`v1/${cls}/${tenantId}/`) across all cursor pages,
   * and verifies empty post-purge.
   */
  async purgeTenantArtifacts(tenantId: string): Promise<{
    readonly deletedCount: number;
    readonly pagesScanned: number;
    readonly verifiedEmpty: boolean;
  }> {
    const cleanTenant = assertSegmentId(tenantId, "tenantId");

    // Install tombstone first so concurrent queue consumers drop writes immediately.
    await this.bucket.put(
      this.tombstoneKey(cleanTenant),
      JSON.stringify({ tenantId: cleanTenant, erasedAtIso: new Date(this.nowMs()).toISOString() }),
    );

    let deletedCount = 0;
    let pagesScanned = 0;

    for (const cls of ALL_RETENTION_CLASSES) {
      const prefix = `v1/${cls}/${cleanTenant}/`;
      let cursor: string | undefined;
      for (;;) {
        const page = await this.bucket.list({
          prefix,
          ...(cursor !== undefined ? { cursor } : {}),
        });
        pagesScanned += 1;
        if (page.objects.length > 0) {
          const keys = page.objects.map((o) => o.key);
          await this.bucket.delete(keys);
          deletedCount += keys.length;
        }
        if (!page.truncated || page.cursor === undefined) {
          break;
        }
        cursor = page.cursor;
      }
    }

    // Post-purge verification across all retention classes
    let verifiedEmpty = true;
    for (const cls of ALL_RETENTION_CLASSES) {
      const prefix = `v1/${cls}/${cleanTenant}/`;
      const check = await this.bucket.list({ prefix, limit: 1 });
      if (check.objects.length > 0) {
        verifiedEmpty = false;
        break;
      }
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
      throw new Error(`CloudflareCompoundingQueue: queue jurisdiction must be "eu" (got ${queue.jurisdiction})`);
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
    const bytes = new TextEncoder().encode(JSON.stringify(cleanMsg)).byteLength;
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
 * - erased-tenant tombstone drop (`msg.ack()` with zero writes / zero LLM calls)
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
      const cleanEnvelope = assertMinimalOrchestratorPayload(
        msg.body.envelope,
        "queue",
        deps.telemetry,
      );

      // Tombstone check prevents Art. 17 queue resurrection.
      if (await deps.artifactStore.isTenantErased(cleanEnvelope.tenantId)) {
        msg.ack();
        acked += 1;
        continue;
      }

      if (msg.body.kind === "forensics_batch") {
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
        continue;
      }

      // Deterministic $0 novelty gate
      const warrantsSynthesis = cleanEnvelope.novel === true || cleanEnvelope.escalated === true;
      if (!warrantsSynthesis) {
        skippedNovelty += 1;
        msg.ack();
        acked += 1;
        continue;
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
        continue;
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
    } catch (err) {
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
