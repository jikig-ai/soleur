/**
 * Pure provider-agnostic domain contracts and ports for ADR-344 Gate 1.
 *
 * Contains ZERO Cloudflare runtime types so all domain orchestration, fencing,
 * merge-admission, compounding, and cost logic stays portable across
 * OrchestratorProvider implementations (Cloudflare Workflows vs. Hetzner EU Restate).
 */

/** Strict identifier segment regex for tenant/project/run/artifact/repo path segments. */
export const SEGMENT_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;

/** Control characters and Unicode line/paragraph separators (escape-only form). */
export const CONTROL_OR_SEP_RE = /[\x00-\x1f\x7f\u2028\u2029]/;

/** Maximum byte size for orchestrator event/queue envelopes (ADR-344 Invariant 8). */
export const MAX_ORCHESTRATOR_ENVELOPE_BYTES = 64 * 1024;

/** Maximum byte size for pre-redaction artifact inputs. */
export const MAX_ARTIFACT_INPUT_BYTES = 256 * 1024;

export type Stage =
  | "brainstorm"
  | "plan"
  | "implement"
  | "ci_gate"
  | "review"
  | "approval_wait"
  | "ship"
  | "main_repair";

export type RunStatus =
  | "pending"
  | "running"
  | "waiting_approval"
  | "waiting_stage"
  | "queued_merge"
  | "succeeded"
  | "failed"
  | "timed_out"
  | "cancelled";

export type ShipSubstate =
  | "none"
  | "evaluating_admission"
  | "enqueued"
  | "merging"
  | "verifying_deploy"
  | "completed"
  | "remediation_required";

export type HealthVerdict = "healthy" | "degraded" | "unhealthy" | "unknown";

export type RollbackClass =
  | "safe_auto_revert"
  | "feature_flag_disable"
  | "forward_fix_only";

export type AuthorizationLane = "normal" | "repair";

export type ApprovalType = "spec" | "implementation" | "deployment" | "spend_cap";

export type ApprovalStatus =
  | "pending"
  | "approved"
  | "consumed"
  | "rejected"
  | "expired";

export type ArtifactRetentionClass =
  | "forensic-transcripts"
  | "structured-evidence"
  | "stage-manifests";

export type SensitivePatternClass =
  | "anthropic_key"
  | "openai_key"
  | "github_token"
  | "aws_access_key"
  | "stripe_key"
  | "doppler_token"
  | "supabase_token"
  | "pem_private_key"
  | "age_secret_key"
  | "jwt_token"
  | "auth_header"
  | "credentialed_url"
  | "email_address"
  | "ipv6_address"
  | "ipv4_address";

export type GuardRefusalReason =
  | "unknown_envelope_field_refused"
  | "prototype_pollution_refused"
  | "envelope_too_large"
  | "invalid_envelope_value"
  | "unredacted_payload_refused"
  | "unredacted_artifact_refused"
  | "artifact_too_large"
  | "invalid_segment_id"
  | "cross_tenant_read_refused"
  | "tenant_erased"
  | "invalid_event_type"
  | "event_type_too_long"
  | "invalid_signature"
  | "timestamp_out_of_window"
  | "nonce_replay"
  | "payload_too_large"
  | "stale_execution_epoch"
  | "run_already_terminal"
  | "callback_field_mismatch"
  | "stale_fencing_token"
  | "stale_guard_epoch"
  | "repair_lane_unauthorized"
  | "unsafe_auto_revert_refused"
  | "main_guard_paused"
  | "main_guard_unhealthy"
  | "merge_queue_direct_merge_refused"
  | "ruleset_preflight_unavailable"
  | "merge_queue_not_serialized_for_tier2"
  | "tier2_deployment_approval_required"
  | "expected_head_oid_mismatch"
  | "andon_clear_precondition_failed"
  | "invalid_url_scheme"
  | "dispatch_timeout"
  | "live_flag_required"
  | "keyward_account_forbidden"
  | "legacy_account_forbidden"
  | "account_not_in_staging_allowlist"
  | "production_tunnel_forbidden"
  | "host_not_in_staging_allowlist"
  | "https_required";

export interface HealthSignal {
  readonly source: "ci" | "deploy" | "service_health";
  readonly verdict: HealthVerdict;
  readonly observedAtIso: string;
  readonly ttlSeconds: number;
  readonly commitSha: string;
  readonly deployedSha?: string;
}

export interface RepairLease {
  readonly runId: string;
  readonly prNumber: number;
  readonly fencingToken: number;
  readonly guardEpoch: number;
  readonly acquiredAtIso: string;
  readonly expiresAtIso: string;
  readonly attestationMac: string;
}

export interface RepoGuardState {
  readonly repoId: string;
  readonly currentMainSha: string;
  readonly fencingToken: number;
  readonly guardEpoch: number;
  readonly normalMergesPaused: boolean;
  readonly allowPipelinedDeploys: boolean;
  readonly ciSignal: HealthSignal | null;
  readonly deploySignal: HealthSignal | null;
  readonly serviceSignal: HealthSignal | null;
  readonly activeRepairLease: RepairLease | null;
  readonly updatedAtIso: string;
}

export interface RunExecutionOwnership {
  readonly runId: string;
  readonly executionEpoch: number;
  readonly stage: Stage;
  readonly stageAttempt: number;
  readonly opKey: string;
}

export interface RunState {
  readonly runId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly repoId: string;
  readonly status: RunStatus;
  readonly stage: Stage;
  readonly stageAttempt: number;
  readonly executionEpoch: number;
  readonly shipSubstate: ShipSubstate;
  readonly retryCount: number;
  readonly version: number;
  readonly terminationReason?: string;
  readonly updatedAtIso: string;
}

export interface ArtifactManifest {
  readonly key: string;
  readonly retentionClass: ArtifactRetentionClass;
  readonly tenantId: string;
  readonly projectId: string;
  readonly runId: string;
  readonly artifactId: string;
  readonly sha256Hex: string;
  readonly sizeBytes: number;
  readonly redacted: true;
  readonly createdAtIso: string;
}

export interface ApprovalRecord {
  readonly approvalId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly runId: string;
  readonly approvalType: ApprovalType;
  readonly status: ApprovalStatus;
  readonly artifactDigest: string;
  readonly headSha: string | null;
  readonly policyVersion: string;
  readonly requestedBy: string;
  readonly approvedBy: string | null;
  readonly approvedAtIso: string | null;
  readonly consumedAtIso: string | null;
  readonly expiresAtIso: string;
  readonly revokedAtIso: string | null;
}

/** Closed-allowlist orchestrator envelope (ADR-344 Invariant 8). */
export interface MinimalOrchestratorEnvelope {
  readonly runId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly repoId?: string;
  readonly stage?: Stage;
  readonly stageAttempt?: number;
  readonly executionEpoch?: number;
  readonly opKey?: string;
  readonly eventType?: string;
  readonly status?: RunStatus;
  readonly outcome?: string;
  readonly headSha?: string;
  readonly fencingToken?: number;
  readonly guardEpoch?: number;
  readonly retryCount?: number;
  readonly spendMicroUsd?: number;
  readonly artifactKey?: string;
  readonly artifactSha256?: string;
  readonly retentionClass?: ArtifactRetentionClass;
  readonly novel?: boolean;
  readonly escalated?: boolean;
  readonly tsIso?: string;
}

export interface TelemetryEvent {
  readonly event: string;
  readonly level: "info" | "warning" | "error";
  readonly reason?: string;
  readonly surface?: string;
  readonly runId?: string;
  readonly repoId?: string;
  readonly tenantId?: string;
  readonly extra?: Readonly<Record<string, string | number | boolean>>;
}

export interface TelemetrySink {
  emit(event: TelemetryEvent): void;
}

/** Provider-agnostic run-state persistence port with optimistic concurrency. */
export interface RunStateRepository {
  getRun(runId: string): Promise<RunState | null>;
  createRun(state: RunState): Promise<void>;
  transitionRun(
    runId: string,
    expectedVersion: number,
    patch: Partial<Omit<RunState, "runId" | "tenantId" | "projectId" | "repoId" | "version">>,
  ): Promise<{ readonly ok: true; readonly state: RunState } | { readonly ok: false; readonly reason: string }>;
}

/** Provider-agnostic durable workflow orchestrator port (ADR-344 §2.2). */
export interface OrchestratorProvider {
  readonly providerId: string;
  startRun(input: {
    readonly runId: string;
    readonly tenantId: string;
    readonly projectId: string;
    readonly repoId: string;
    readonly stage: Stage;
    readonly stageAttempt: number;
    readonly executionEpoch: number;
    readonly opKey: string;
    readonly timeoutMs: number;
  }): Promise<{ readonly instanceId: string }>;
  deliverEvent(input: {
    readonly runId: string;
    readonly domainEventType: string;
    readonly payload: MinimalOrchestratorEnvelope;
  }): Promise<{ readonly normalizedType: string }>;
  cancelRun(runId: string): Promise<void>;
}

export interface OrchestratorFactory {
  createProvider(jurisdiction: "eu"): OrchestratorProvider;
}

export interface FencingLeaseResult {
  readonly granted: boolean;
  readonly reason?: GuardRefusalReason;
  readonly fencingToken: number;
  readonly guardEpoch: number;
  readonly state: RepoGuardState;
}

export interface CoordinatorAdmissionResult {
  readonly admitted: boolean;
  readonly reason?: GuardRefusalReason;
  readonly fencingToken: number;
  readonly guardEpoch: number;
  readonly currentMainSha: string;
  readonly normalMergesPaused: boolean;
}

/** Provider-agnostic repository coordinator port (DIP boundary for MergeService). */
export interface RepositoryCoordinator {
  getState(repoId: string): Promise<RepoGuardState>;
  recordHealthSignal(
    repoId: string,
    signal: HealthSignal,
    opts?: { readonly currentMainSha?: string; readonly allowPipelinedDeploys?: boolean },
  ): Promise<{ readonly state: RepoGuardState; readonly persisted: boolean }>;
  acquireLease(input: {
    readonly repoId: string;
    readonly lane: AuthorizationLane;
    readonly runId: string;
    readonly prNumber: number;
    readonly ttlSeconds?: number;
  }): Promise<FencingLeaseResult>;
  verifyAdmission(input: {
    readonly repoId: string;
    readonly lane: AuthorizationLane;
    readonly fencingToken: number;
    readonly guardEpoch: number;
    readonly runId?: string;
    readonly prNumber?: number;
    readonly repairAttestationMac?: string;
  }): Promise<CoordinatorAdmissionResult>;
  tripAndon(input: {
    readonly repoId: string;
    readonly reason: string;
    readonly failingSignal?: HealthSignal;
  }): Promise<RepoGuardState>;
  clearAndon(input: {
    readonly repoId: string;
    readonly currentMainSha: string;
    readonly releaseRepairRunId?: string;
  }): Promise<{ readonly cleared: boolean; readonly reason?: GuardRefusalReason; readonly state: RepoGuardState }>;
}

/** Provider-agnostic pre-redacted artifact storage port (ADR-344 §1.8). */
export interface ArtifactStore {
  writeArtifact(input: {
    readonly tenantId: string;
    readonly projectId: string;
    readonly runId: string;
    readonly artifactId: string;
    readonly retentionClass: ArtifactRetentionClass;
    readonly rawContent: string;
    readonly redacted?: boolean;
  }): Promise<ArtifactManifest>;
  readArtifact(tenantId: string, key: string): Promise<string | null>;
  purgeTenantArtifacts(tenantId: string): Promise<{
    readonly deletedCount: number;
    readonly pagesScanned: number;
    readonly verifiedEmpty: boolean;
  }>;
  isTenantErased(tenantId: string): Promise<boolean>;
}

export interface CompoundingMessage {
  readonly kind: "compound_event" | "forensics_batch";
  readonly envelope: MinimalOrchestratorEnvelope;
}

/** Provider-agnostic async compounding queue port. */
export interface CompoundingQueue {
  enqueue(message: CompoundingMessage): Promise<{ readonly bytes: number }>;
}

/** Structured fail-closed error carrying a closed-vocabulary reason code. */
export class GuardRefusalError extends Error {
  readonly reason: GuardRefusalReason;
  readonly statusCode: number;
  readonly safeExtra: Readonly<Record<string, string | number | boolean>>;

  constructor(
    reason: GuardRefusalReason,
    statusCode: number,
    message: string,
    safeExtra: Readonly<Record<string, string | number | boolean>> = {},
  ) {
    super(message);
    this.name = "GuardRefusalError";
    this.reason = reason;
    this.statusCode = statusCode;
    this.safeExtra = safeExtra;
  }
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/**
 * Validates an identifier segment against SEGMENT_ID_RE and rejects path traversal or control chars.
 */
export function assertSegmentId(value: unknown, fieldName: string): string {
  if (typeof value !== "string" || CONTROL_OR_SEP_RE.test(value) || !SEGMENT_ID_RE.test(value)) {
    throw new GuardRefusalError(
      "invalid_segment_id",
      400,
      `Invalid segment identifier for ${fieldName}`,
      { field: fieldName },
    );
  }
  return value;
}

/**
 * Parses an ISO-8601 timestamp string into epoch milliseconds, rejecting NaN or control characters.
 */
export function parseIsoTimestampMs(value: unknown, fieldName: string): number {
  if (typeof value !== "string" || value.length === 0 || value.length > 64 || CONTROL_OR_SEP_RE.test(value)) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      `Invalid ISO timestamp for ${fieldName}`,
      { field: fieldName },
    );
  }
  const ms = Date.parse(value);
  if (!Number.isFinite(ms)) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      `Unparseable ISO timestamp for ${fieldName}`,
      { field: fieldName },
    );
  }
  return ms;
}

/**
 * Linear-time email scanner (zero regex backtracking) to prevent ReDoS on crafted inputs.
 */
export function containsEmailAddress(input: string): boolean {
  let idx = input.indexOf("@");
  while (idx !== -1) {
    let left = idx - 1;
    while (left >= 0 && isEmailLocalChar(input.charCodeAt(left))) {
      left -= 1;
    }
    const localLen = idx - 1 - left;

    let right = idx + 1;
    let dotSeen = false;
    let labelLen = 0;
    let lastLabelLen = 0;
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
    lastLabelLen = labelLen;
    if (localLen >= 1 && localLen <= 64 && validDomain && dotSeen && lastLabelLen >= 2 && lastLabelLen <= 24) {
      return true;
    }
    idx = input.indexOf("@", idx + 1);
  }
  return false;
}

function isEmailLocalChar(code: number): boolean {
  return (
    (code >= 48 && code <= 57) || // 0-9
    (code >= 65 && code <= 90) || // A-Z
    (code >= 97 && code <= 122) || // a-z
    code === 46 || // .
    code === 95 || // _
    code === 37 || // %
    code === 43 || // +
    code === 45 // -
  );
}

function isEmailDomainChar(code: number): boolean {
  return (
    (code >= 48 && code <= 57) || // 0-9
    (code >= 65 && code <= 90) || // A-Z
    (code >= 97 && code <= 122) || // a-z
    code === 46 || // .
    code === 45 // -
  );
}

const SECRET_PATTERNS: ReadonlyArray<{
  readonly kind: SensitivePatternClass;
  readonly re: RegExp;
}> = [
  { kind: "anthropic_key", re: /\bsk-ant-[A-Za-z0-9_-]{12,}/ },
  { kind: "openai_key", re: /\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{20,}/ },
  { kind: "github_token", re: /\b(?:ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_.-]{16,}/ },
  { kind: "aws_access_key", re: /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/ },
  { kind: "stripe_key", re: /\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}/ },
  { kind: "doppler_token", re: /\bdp\.(?:st|pt|ct|sa)\.[A-Za-z0-9_.-]{16,}/ },
  { kind: "supabase_token", re: /\bsbp_[A-Za-z0-9]{20,}/ },
  { kind: "pem_private_key", re: /-----BEGIN [A-Z0-9 ]{0,32}PRIVATE KEY-----/ },
  { kind: "age_secret_key", re: /\bAGE-SECRET-KEY-1[0-9A-Z]{20,}/ },
  { kind: "jwt_token", re: /\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/ },
  { kind: "auth_header", re: /\b(?:Authorization|Cookie|Set-Cookie|X-Api-Key|CF-Access-Client-Secret)\s*:\s*\S+/i },
  { kind: "auth_header", re: /\bBearer\s+[A-Za-z0-9._~+/=-]{16,}/ },
  { kind: "credentialed_url", re: /\bhttps?:\/\/[^/\s:@]{1,64}:[^/\s@]{1,128}@[^\s/]+/i },
  // IPv6 checked strictly before IPv4 so IPv4-mapped IPv6 does not misclassify.
  { kind: "ipv6_address", re: /\b(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}\b/ },
  { kind: "ipv4_address", re: /\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b/ },
];

/**
 * Returns the first sensitive secret/PII class detected in `input`, or null if clean.
 * Never returns matched secret characters.
 */
export function detectSensitivePatternClass(input: string): SensitivePatternClass | null {
  for (const entry of SECRET_PATTERNS) {
    if (entry.re.test(input)) {
      return entry.kind;
    }
  }
  if (containsEmailAddress(input)) {
    return "email_address";
  }
  return null;
}

const ALLOWED_STAGES: ReadonlySet<string> = new Set<Stage>([
  "brainstorm",
  "plan",
  "implement",
  "ci_gate",
  "review",
  "approval_wait",
  "ship",
  "main_repair",
]);

const ALLOWED_RUN_STATUSES: ReadonlySet<string> = new Set<RunStatus>([
  "pending",
  "running",
  "waiting_approval",
  "waiting_stage",
  "queued_merge",
  "succeeded",
  "failed",
  "timed_out",
  "cancelled",
]);

const ALLOWED_RETENTION_CLASSES: ReadonlySet<string> = new Set<ArtifactRetentionClass>([
  "forensic-transcripts",
  "structured-evidence",
  "stage-manifests",
]);

const ALLOWED_ENVELOPE_KEYS: ReadonlySet<string> = new Set([
  "runId",
  "tenantId",
  "projectId",
  "repoId",
  "stage",
  "stageAttempt",
  "executionEpoch",
  "opKey",
  "eventType",
  "status",
  "outcome",
  "headSha",
  "fencingToken",
  "guardEpoch",
  "retryCount",
  "spendMicroUsd",
  "artifactKey",
  "artifactSha256",
  "retentionClass",
  "novel",
  "escalated",
  "tsIso",
]);

const FORBIDDEN_PROTO_KEYS: ReadonlySet<string> = new Set([
  "__proto__",
  "constructor",
  "prototype",
]);

const SHA_RE = /^[a-f0-9]{7,64}$/;
const R2_ARTIFACT_KEY_RE =
  /^v1\/(forensic-transcripts|structured-evidence|stage-manifests)\/[a-z0-9][a-z0-9_-]{0,63}\/[a-z0-9][a-z0-9_-]{0,63}\/[a-z0-9][a-z0-9_-]{0,63}\/[a-z0-9][a-z0-9_-]{0,63}\.json$/;
const OP_KEY_RE = /^[a-zA-Z0-9._:-]{1,128}$/;
const OUTCOME_RE = /^[a-z0-9_:-]{1,64}$/;
const EVENT_TYPE_ENVELOPE_RE = /^[a-zA-Z0-9_.-]{1,100}$/;

function assertCleanBoundedString(
  raw: unknown,
  field: string,
  maxLen: number,
  pattern?: RegExp,
): string {
  if (typeof raw !== "string" || raw.length === 0 || raw.length > maxLen || CONTROL_OR_SEP_RE.test(raw)) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      `Invalid string value for ${field}`,
      { field },
    );
  }
  const sensitive = detectSensitivePatternClass(raw);
  if (sensitive !== null) {
    throw new GuardRefusalError(
      "unredacted_payload_refused",
      422,
      `Sensitive pattern (${sensitive}) refused in orchestrator envelope`,
      { field, patternClass: sensitive },
    );
  }
  if (pattern !== undefined && !pattern.test(raw)) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      `Format mismatch for ${field}`,
      { field },
    );
  }
  return raw;
}

function assertNonNegativeSafeInt(raw: unknown, field: string): number {
  if (typeof raw !== "number" || !Number.isSafeInteger(raw) || raw < 0) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      `Expected non-negative safe integer for ${field}`,
      { field },
    );
  }
  return raw;
}

function isStage(value: string): value is Stage {
  return ALLOWED_STAGES.has(value);
}

function isRunStatus(value: string): value is RunStatus {
  return ALLOWED_RUN_STATUSES.has(value);
}

function isRetentionClass(value: string): value is ArtifactRetentionClass {
  return ALLOWED_RETENTION_CLASSES.has(value);
}

/**
 * Closed-allowlist object-rebuilding validator for ADR-344 Invariant 8.
 *
 * Refuses prototype-pollution keys, unknown envelope keys, oversized envelopes
 * (>64 KB), control chars / Unicode line separators, and any secret/PII pattern,
 * returning a freshly constructed minimal envelope object.
 */
export function assertMinimalOrchestratorPayload(
  raw: unknown,
  surface: "workflow" | "durable_object" | "queue",
  telemetry?: TelemetrySink,
): MinimalOrchestratorEnvelope {
  if (!isRecord(raw)) {
    throw new GuardRefusalError(
      "invalid_envelope_value",
      400,
      "Orchestrator payload must be a JSON object",
      { surface },
    );
  }

  for (const key of Object.keys(raw)) {
    if (FORBIDDEN_PROTO_KEYS.has(key)) {
      telemetry?.emit({
        event: "redaction_refusal",
        level: "error",
        reason: "prototype_pollution_refused",
        surface,
      });
      throw new GuardRefusalError(
        "prototype_pollution_refused",
        400,
        "Forbidden prototype key in orchestrator payload",
        { surface },
      );
    }
    if (!ALLOWED_ENVELOPE_KEYS.has(key)) {
      telemetry?.emit({
        event: "redaction_refusal",
        level: "error",
        reason: "unknown_envelope_field_refused",
        surface,
        extra: { key },
      });
      throw new GuardRefusalError(
        "unknown_envelope_field_refused",
        400,
        `Unknown field in orchestrator envelope: ${key}`,
        { surface, key },
      );
    }
  }

  try {
    const runId = assertSegmentId(raw["runId"], "runId");
    const tenantId = assertSegmentId(raw["tenantId"], "tenantId");
    const projectId = assertSegmentId(raw["projectId"], "projectId");

    let repoId: string | undefined;
    if (raw["repoId"] !== undefined) {
      repoId = assertSegmentId(raw["repoId"], "repoId");
    }

    let stage: Stage | undefined;
    if (raw["stage"] !== undefined) {
      const s = assertCleanBoundedString(raw["stage"], "stage", 32);
      if (!isStage(s)) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Unknown stage value", { field: "stage" });
      }
      stage = s;
    }

    let stageAttempt: number | undefined;
    if (raw["stageAttempt"] !== undefined) {
      stageAttempt = assertNonNegativeSafeInt(raw["stageAttempt"], "stageAttempt");
    }

    let executionEpoch: number | undefined;
    if (raw["executionEpoch"] !== undefined) {
      executionEpoch = assertNonNegativeSafeInt(raw["executionEpoch"], "executionEpoch");
    }

    let opKey: string | undefined;
    if (raw["opKey"] !== undefined) {
      opKey = assertCleanBoundedString(raw["opKey"], "opKey", 128, OP_KEY_RE);
    }

    let eventType: string | undefined;
    if (raw["eventType"] !== undefined) {
      eventType = assertCleanBoundedString(raw["eventType"], "eventType", 100, EVENT_TYPE_ENVELOPE_RE);
    }

    let status: RunStatus | undefined;
    if (raw["status"] !== undefined) {
      const st = assertCleanBoundedString(raw["status"], "status", 32);
      if (!isRunStatus(st)) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Unknown status value", { field: "status" });
      }
      status = st;
    }

    let outcome: string | undefined;
    if (raw["outcome"] !== undefined) {
      outcome = assertCleanBoundedString(raw["outcome"], "outcome", 64, OUTCOME_RE);
    }

    let headSha: string | undefined;
    if (raw["headSha"] !== undefined) {
      headSha = assertCleanBoundedString(raw["headSha"], "headSha", 64, SHA_RE);
    }

    let fencingToken: number | undefined;
    if (raw["fencingToken"] !== undefined) {
      fencingToken = assertNonNegativeSafeInt(raw["fencingToken"], "fencingToken");
    }

    let guardEpoch: number | undefined;
    if (raw["guardEpoch"] !== undefined) {
      guardEpoch = assertNonNegativeSafeInt(raw["guardEpoch"], "guardEpoch");
    }

    let retryCount: number | undefined;
    if (raw["retryCount"] !== undefined) {
      retryCount = assertNonNegativeSafeInt(raw["retryCount"], "retryCount");
    }

    let spendMicroUsd: number | undefined;
    if (raw["spendMicroUsd"] !== undefined) {
      spendMicroUsd = assertNonNegativeSafeInt(raw["spendMicroUsd"], "spendMicroUsd");
    }

    let artifactKey: string | undefined;
    if (raw["artifactKey"] !== undefined) {
      artifactKey = assertCleanBoundedString(raw["artifactKey"], "artifactKey", 320, R2_ARTIFACT_KEY_RE);
    }

    let artifactSha256: string | undefined;
    if (raw["artifactSha256"] !== undefined) {
      artifactSha256 = assertCleanBoundedString(raw["artifactSha256"], "artifactSha256", 64, SHA_RE);
    }

    let retentionClass: ArtifactRetentionClass | undefined;
    if (raw["retentionClass"] !== undefined) {
      const rc = assertCleanBoundedString(raw["retentionClass"], "retentionClass", 32);
      if (!isRetentionClass(rc)) {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Unknown retentionClass", {
          field: "retentionClass",
        });
      }
      retentionClass = rc;
    }

    let novel: boolean | undefined;
    if (raw["novel"] !== undefined) {
      if (typeof raw["novel"] !== "boolean") {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Expected boolean for novel", { field: "novel" });
      }
      novel = raw["novel"];
    }

    let escalated: boolean | undefined;
    if (raw["escalated"] !== undefined) {
      if (typeof raw["escalated"] !== "boolean") {
        throw new GuardRefusalError("invalid_envelope_value", 400, "Expected boolean for escalated", {
          field: "escalated",
        });
      }
      escalated = raw["escalated"];
    }

    let tsIso: string | undefined;
    if (raw["tsIso"] !== undefined) {
      parseIsoTimestampMs(raw["tsIso"], "tsIso");
      tsIso = assertCleanBoundedString(raw["tsIso"], "tsIso", 64);
    }

    const rebuilt: MinimalOrchestratorEnvelope = {
      runId,
      tenantId,
      projectId,
      ...(repoId !== undefined ? { repoId } : {}),
      ...(stage !== undefined ? { stage } : {}),
      ...(stageAttempt !== undefined ? { stageAttempt } : {}),
      ...(executionEpoch !== undefined ? { executionEpoch } : {}),
      ...(opKey !== undefined ? { opKey } : {}),
      ...(eventType !== undefined ? { eventType } : {}),
      ...(status !== undefined ? { status } : {}),
      ...(outcome !== undefined ? { outcome } : {}),
      ...(headSha !== undefined ? { headSha } : {}),
      ...(fencingToken !== undefined ? { fencingToken } : {}),
      ...(guardEpoch !== undefined ? { guardEpoch } : {}),
      ...(retryCount !== undefined ? { retryCount } : {}),
      ...(spendMicroUsd !== undefined ? { spendMicroUsd } : {}),
      ...(artifactKey !== undefined ? { artifactKey } : {}),
      ...(artifactSha256 !== undefined ? { artifactSha256 } : {}),
      ...(retentionClass !== undefined ? { retentionClass } : {}),
      ...(novel !== undefined ? { novel } : {}),
      ...(escalated !== undefined ? { escalated } : {}),
      ...(tsIso !== undefined ? { tsIso } : {}),
    };

    const encodedBytes = new TextEncoder().encode(JSON.stringify(rebuilt)).byteLength;
    if (encodedBytes > MAX_ORCHESTRATOR_ENVELOPE_BYTES) {
      throw new GuardRefusalError(
        "envelope_too_large",
        413,
        `Orchestrator envelope exceeds ${MAX_ORCHESTRATOR_ENVELOPE_BYTES} bytes`,
        { surface, bytes: encodedBytes },
      );
    }

    return rebuilt;
  } catch (err) {
    if (err instanceof GuardRefusalError && err.reason === "unredacted_payload_refused") {
      telemetry?.emit({
        event: "redaction_refusal",
        level: "error",
        reason: err.reason,
        surface,
        extra: err.safeExtra,
      });
    }
    throw err;
  }
}
