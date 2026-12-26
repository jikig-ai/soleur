/**
 * Pure leaf module: imports ZERO app/Sentry/Supabase/Next/encryption modules.
 *
 * Versioned wire protocol contract for `#9773` (`D7-06` / `#9846` `S4`)
 * `RemoteQuery` control-plane <-> per-tenant executor communication.
 *
 * Strictly erasable TypeScript syntax (zero `enum`, zero runtime `namespace`,
 * zero constructor parameter properties) so Node native TS execution runs it
 * directly without a bundler.
 */

export const EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION = "executor.remote-query.v1" as const;

export const CONTROL_TO_EXECUTOR_TYPES = Object.freeze([
  "init",
  "user_message",
  "approval_decision",
  "tool_rpc_result",
  "ack_posture",
  "jwt_refresh",
  "interrupt",
  "close",
] as const);

export const EXECUTOR_TO_CONTROL_TYPES = Object.freeze([
  "sdk_message",
  "approval_request",
  "tool_rpc",
  "telemetry",
  "session_id",
  "fatal",
  "exit",
] as const);

export const REMOTE_QUERY_PERSONAS = Object.freeze(["command_center", "support"] as const);
export const REMOTE_QUERY_GATE_KINDS = Object.freeze([
  "review_gate",
  "disclosure",
  "cost_cap",
  "credential_vend",
] as const);
export const REMOTE_QUERY_APPROVAL_DECISIONS = Object.freeze([
  "allow",
  "deny",
  "timeout",
  "cancelled",
] as const);
export const REMOTE_QUERY_NETWORK_MODES = Object.freeze(["offline", "broker_hop"] as const);
export const REMOTE_QUERY_CLOSE_REASONS = Object.freeze([
  "disconnected",
  "stale-resume",
  "auth-failed",
  "workspace-recloned",
  "installation-not-bound",
] as const);

export const MAX_WIRE_TRAVERSAL_DEPTH = 32;
export const MAX_WIRE_VISITED_NODES = 10_000;
export const ATTEMPT_ID_PATTERN = /^[a-zA-Z0-9_-]{1,64}$/;

export type RemoteQueryPersona = (typeof REMOTE_QUERY_PERSONAS)[number];
export type RemoteQueryGateKind = (typeof REMOTE_QUERY_GATE_KINDS)[number];
export type RemoteQueryApprovalDecision = (typeof REMOTE_QUERY_APPROVAL_DECISIONS)[number];
export type RemoteQueryNetworkMode = (typeof REMOTE_QUERY_NETWORK_MODES)[number];
export type RemoteQueryCloseReason = (typeof REMOTE_QUERY_CLOSE_REASONS)[number];

export type RemoteQueryInitMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "init";
  readonly attemptId: string;
  readonly persona: RemoteQueryPersona;
  readonly workspaceId: string;
  readonly userId: string;
  readonly conversationId: string;
  readonly cwd: string;
  readonly pluginPath: string;
  readonly systemPrompt: string;
  readonly resumeSessionId?: string;
  readonly sessionId?: string | null;
  readonly routineAuthoring?: boolean;
  readonly crmLead?: boolean;
};

export type RemoteQueryUserMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "user_message";
  readonly turnId: string;
  readonly seq: number;
  readonly text: string;
};

export type RemoteQueryApprovalDecisionMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "approval_decision";
  readonly requestId: string;
  readonly gateKind: RemoteQueryGateKind;
  readonly decision: RemoteQueryApprovalDecision;
  readonly reason?: string;
  readonly metadata?: Readonly<Record<string, unknown>>;
};

export type RemoteQueryToolRpcResultMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "tool_rpc_result";
  readonly requestId: string;
  readonly ok: boolean;
  readonly result?: unknown;
  readonly errorCode?: string;
  readonly errorMessage?: string;
  readonly isError?: boolean;
};

export type RemoteQueryAckPostureMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "ack_posture";
  readonly bashAutonomous: boolean;
  readonly networkMode: RemoteQueryNetworkMode;
};

export type RemoteQueryJwtRefreshMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "jwt_refresh";
  readonly leaseEpoch: number;
  readonly refreshNonce: string;
  readonly expiresAt: string;
  readonly revoked: boolean;
};

export type RemoteQueryInterruptMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "interrupt";
  readonly turnId: string;
  readonly seq: number;
  readonly reason: string;
};

export type RemoteQueryCloseMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "close";
  readonly reason: RemoteQueryCloseReason;
  readonly graceMs: number;
};

export type ControlToExecutorMessage =
  | RemoteQueryInitMessage
  | RemoteQueryUserMessage
  | RemoteQueryApprovalDecisionMessage
  | RemoteQueryToolRpcResultMessage
  | RemoteQueryAckPostureMessage
  | RemoteQueryJwtRefreshMessage
  | RemoteQueryInterruptMessage
  | RemoteQueryCloseMessage;

export type RemoteQuerySdkMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "sdk_message";
  readonly turnId: string;
  readonly payload: Readonly<Record<string, unknown>>;
};

export type RemoteQueryApprovalRequestMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "approval_request";
  readonly requestId: string;
  readonly gateKind: RemoteQueryGateKind;
  readonly toolName: string;
  readonly summary: string;
  readonly deadlineMs: number;
};

export type RemoteQueryToolRpcMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "tool_rpc";
  readonly requestId: string;
  readonly toolName: string;
  readonly args: Readonly<Record<string, unknown>>;
};

export type RemoteQueryTelemetryMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "telemetry";
  readonly event: string;
  readonly metrics: Readonly<Record<string, unknown>>;
};

export type RemoteQuerySessionIdMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "session_id";
  readonly sdkSessionId: string;
};

export type RemoteQueryFatalMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "fatal";
  readonly code: string;
  readonly message: string;
};

export type RemoteQueryExitMessage = {
  readonly protocolVersion: typeof EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION;
  readonly type: "exit";
  readonly exitCode: number;
  readonly signal: string | null;
};

export type ExecutorToControlMessage =
  | RemoteQuerySdkMessage
  | RemoteQueryApprovalRequestMessage
  | RemoteQueryToolRpcMessage
  | RemoteQueryTelemetryMessage
  | RemoteQuerySessionIdMessage
  | RemoteQueryFatalMessage
  | RemoteQueryExitMessage;

export type ContractErrorCode =
  | "invalid_payload"
  | "invalid_protocol_version"
  | "unknown_message_type"
  | "unknown_field"
  | "missing_field"
  | "invalid_field_type"
  | "forbidden_secret_field"
  | "forbidden_secret_value"
  | "forbidden_prototype_key"
  | "cyclic_payload"
  | "max_depth_exceeded";

export type ContractFailure = {
  readonly ok: false;
  readonly code: ContractErrorCode;
  readonly message: string;
};

export type SecretCheckResult = { readonly ok: true } | ContractFailure;
export type ParseResult<T> = { readonly ok: true; readonly message: T } | ContractFailure;
export type SerializeResult = { readonly ok: true; readonly json: string } | ContractFailure;

const FORBIDDEN_PROTOTYPE_KEYS = new Set(["__proto__", "constructor", "prototype"]);

// Non-compound / short normalized secret field names. Compound forms (any separator
// variant: snake_case, kebab-case, dot.case, camelCase) are matched by
// FORBIDDEN_SECRET_NORMALIZED_KEY_PATTERN against `normalizeKey(key)`.
const FORBIDDEN_SECRET_NORMALIZED_KEYS = new Set([
  "ghtoken",
  "githubtoken",
  "dopplertoken",
  "proxytlskey",
  "proxyhellohmackey",
  "secret",
  "password",
  "passwd",
  "authorization",
  "proxyauthorization",
  "cookie",
  "bearer",
  "jwt",
  "credential",
  "credentials",
]);

const FORBIDDEN_SECRET_NORMALIZED_KEY_PATTERN =
  /(?:apikey|apisecret|secretkey|servicerole|encryptionkey|privatekey|signingkey|clientsecret|accesstoken|refreshtoken|authtoken|sessiontoken|bearertoken|oauthtoken|capabilitytoken|webhooksecret|hmacsecret|hashpepper|useridpepper|tagpepper|apppassword|applicationcredentials|accesskeyid|secretaccesskey|installationtoken|mgmtapitoken|issuerwtoken|eventkey|manualtriggersecret|apitoken)/;

const FORBIDDEN_SECRET_VALUE_PATTERNS: readonly RegExp[] = Object.freeze([
  /sk-or-v1-[A-Za-z0-9_-]{12,}/,
  /sk-ant-[A-Za-z0-9_-]{12,}/,
  /sk-proj-[A-Za-z0-9_-]{12,}/,
  /(?:sk|rk)_live_[A-Za-z0-9]{16,}/,
  /whsec_[A-Za-z0-9]{16,}/,
  /gh[pousr]_[A-Za-z0-9]{16,}/,
  /github_pat_[A-Za-z0-9_]{20,}/,
  /sbp_[A-Za-z0-9]{16,}/,
  /sb_secret_[A-Za-z0-9_-]{12,}/,
  /dp\.(?:st|pt|ct|sa)\.[A-Za-z0-9._-]{12,}/,
  /sntry[su]_[A-Za-z0-9_-]{12,}/,
  /(?:AKIA|ASIA)[0-9A-Z]{16}/,
  /Bearer\s+[A-Za-z0-9._~+/=-]{16,}/,
  /eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/,
  /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----/,
]);

function normalizeKey(key: string): string {
  return key.toLowerCase().replace(/[^a-z0-9]/g, "");
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const proto: unknown = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function isNonEmptyString(value: unknown): value is string {
  return typeof value === "string" && value.length > 0;
}

function isFiniteNonNegativeInt(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= 0;
}

function isOneOf<T extends string>(value: unknown, allowed: readonly T[]): value is T {
  return typeof value === "string" && (allowed as readonly string[]).includes(value);
}

function fail(code: ContractErrorCode, message: string): ContractFailure {
  return { ok: false, code, message };
}

function matchesSecretValuePattern(text: string): boolean {
  for (const re of FORBIDDEN_SECRET_VALUE_PATTERNS) {
    if (re.test(text)) return true;
  }
  return false;
}

type CloneResult =
  | { readonly ok: true; readonly value: unknown }
  | ContractFailure;

function validateAndClone(value: unknown): CloneResult {
  const visiting = new WeakSet<object>();
  let visitedNodes = 0;

  function walk(node: unknown, path: string, depth: number): CloneResult {
    if (depth > MAX_WIRE_TRAVERSAL_DEPTH) {
      return fail("max_depth_exceeded", `Payload exceeded max depth ${MAX_WIRE_TRAVERSAL_DEPTH} at ${path}`);
    }
    visitedNodes += 1;
    if (visitedNodes > MAX_WIRE_VISITED_NODES) {
      return fail("max_depth_exceeded", `Payload exceeded max node count ${MAX_WIRE_VISITED_NODES} at ${path}`);
    }

    if (node === null || node === undefined || typeof node === "boolean") {
      return { ok: true, value: node };
    }
    if (typeof node === "number") {
      if (!Number.isFinite(node)) {
        return fail("invalid_field_type", `Non-finite number not allowed at ${path}`);
      }
      return { ok: true, value: node };
    }
    if (typeof node === "string") {
      if (matchesSecretValuePattern(node)) {
        return fail("forbidden_secret_value", `Forbidden secret value pattern detected at ${path}`);
      }
      return { ok: true, value: node };
    }
    if (typeof node !== "object") {
      return fail("invalid_field_type", `Non-JSON value (${typeof node}) not allowed at ${path}`);
    }

    if (visiting.has(node)) {
      return fail("cyclic_payload", `Cyclic reference detected at ${path}`);
    }

    if (Array.isArray(node)) {
      if (node.length > MAX_WIRE_VISITED_NODES) {
        return fail("max_depth_exceeded", `Array length exceeded max node budget at ${path}`);
      }
      if (Object.getOwnPropertySymbols(node).length > 0) {
        return fail("invalid_field_type", `Symbol properties not allowed at ${path}`);
      }
      if ("toJSON" in node) {
        return fail("invalid_field_type", `Custom toJSON hook not allowed at ${path}`);
      }
      visiting.add(node);
      const out: unknown[] = new Array<unknown>(node.length);
      for (let i = 0; i < node.length; i += 1) {
        const desc = Object.getOwnPropertyDescriptor(node, i);
        if (desc && (desc.get !== undefined || desc.set !== undefined)) {
          visiting.delete(node);
          return fail("invalid_field_type", `Accessor property not allowed at ${path}[${i}]`);
        }
        const res = walk(node[i], `${path}[${i}]`, depth + 1);
        if (!res.ok) {
          visiting.delete(node);
          return res;
        }
        out[i] = res.value;
      }
      visiting.delete(node);
      return { ok: true, value: out };
    }

    if (!isPlainRecord(node)) {
      return fail("invalid_field_type", `Non-plain object not allowed at ${path}`);
    }
    if (Object.getOwnPropertySymbols(node).length > 0) {
      return fail("invalid_field_type", `Symbol keys not allowed at ${path}`);
    }
    if ("toJSON" in node) {
      return fail("invalid_field_type", `Custom toJSON hook not allowed at ${path}`);
    }

    visiting.add(node);
    const out: Record<string, unknown> = {};
    for (const key of Object.getOwnPropertyNames(node)) {
      if (FORBIDDEN_PROTOTYPE_KEYS.has(key)) {
        visiting.delete(node);
        return fail("forbidden_prototype_key", `Forbidden prototype key at ${path}`);
      }
      const desc = Object.getOwnPropertyDescriptor(node, key);
      if (!desc || desc.get !== undefined || desc.set !== undefined) {
        visiting.delete(node);
        return fail("invalid_field_type", `Accessor property not allowed at ${path}`);
      }
      if (matchesSecretValuePattern(key)) {
        visiting.delete(node);
        return fail("forbidden_secret_value", `Forbidden secret value pattern detected in object key at ${path}`);
      }
      const norm = normalizeKey(key);
      if (
        FORBIDDEN_SECRET_NORMALIZED_KEYS.has(norm) ||
        FORBIDDEN_SECRET_NORMALIZED_KEY_PATTERN.test(norm)
      ) {
        visiting.delete(node);
        return fail("forbidden_secret_field", `Forbidden secret field name at ${path}`);
      }
      const res = walk(desc.value, `${path}.${key}`, depth + 1);
      if (!res.ok) {
        visiting.delete(node);
        return res;
      }
      if (res.value !== undefined) {
        out[key] = res.value;
      }
    }
    visiting.delete(node);
    return { ok: true, value: out };
  }

  return walk(value, "$", 0);
}

/**
 * Recursively verify that a wire payload contains no prototype-pollution keys,
 * non-plain objects, `.toJSON()` hooks, accessors, non-JSON primitives, cycles,
 * excessive nesting, forbidden secret key names, or secret value prefixes.
 * Benign telemetry keys such as `input_tokens`, `output_tokens`, and `tokenUsage` pass.
 */
export function assertNoForbiddenSecretFields(value: unknown): SecretCheckResult {
  const checked = validateAndClone(value);
  if (!checked.ok) return checked;
  return { ok: true };
}

function checkAllowedKeys(obj: Record<string, unknown>, allowed: readonly string[]): ContractFailure | null {
  const set = new Set(allowed);
  for (const key of Object.keys(obj)) {
    if (!set.has(key)) {
      return fail("unknown_field", `Unexpected envelope field "${key}"`);
    }
  }
  return null;
}

/**
 * Parse and strictly validate an inbound or outbound control-to-executor wire frame,
 * returning a freshly cloned plain message object free of secrets and unknown fields.
 */
export function parseControlToExecutorMessage(input: unknown): ParseResult<ControlToExecutorMessage> {
  if (!isPlainRecord(input)) {
    return fail("invalid_payload", "Control message must be a plain object");
  }
  const cloned = validateAndClone(input);
  if (!cloned.ok) return cloned;
  if (!isPlainRecord(cloned.value)) {
    return fail("invalid_payload", "Control message must be a plain object");
  }
  const safe = cloned.value;

  if (safe.protocolVersion !== EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION) {
    return fail("invalid_protocol_version", "Invalid or missing protocolVersion");
  }
  if (!isOneOf(safe.type, CONTROL_TO_EXECUTOR_TYPES)) {
    return fail("unknown_message_type", "Unknown control-to-executor message type");
  }

  switch (safe.type) {
    case "init": {
      const unknownKey = checkAllowedKeys(safe, [
        "protocolVersion",
        "type",
        "attemptId",
        "persona",
        "workspaceId",
        "userId",
        "conversationId",
        "cwd",
        "pluginPath",
        "systemPrompt",
        "resumeSessionId",
        "sessionId",
        "routineAuthoring",
        "crmLead",
      ]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.attemptId) || !ATTEMPT_ID_PATTERN.test(safe.attemptId)) {
        return fail("invalid_field_type", "init.attemptId must match attempt id pattern");
      }
      if (!isOneOf(safe.persona, REMOTE_QUERY_PERSONAS)) {
        return fail("missing_field", "init.persona is required and must be command_center or support");
      }
      if (
        !isNonEmptyString(safe.workspaceId) ||
        !isNonEmptyString(safe.userId) ||
        !isNonEmptyString(safe.conversationId) ||
        !isNonEmptyString(safe.cwd) ||
        !isNonEmptyString(safe.pluginPath) ||
        !isNonEmptyString(safe.systemPrompt)
      ) {
        return fail("missing_field", "init required string fields must be non-empty strings");
      }
      if (safe.resumeSessionId !== undefined && !isNonEmptyString(safe.resumeSessionId)) {
        return fail("invalid_field_type", "init.resumeSessionId must be a non-empty string");
      }
      if (safe.sessionId !== undefined && safe.sessionId !== null && !isNonEmptyString(safe.sessionId)) {
        return fail("invalid_field_type", "init.sessionId must be string or null");
      }
      if (safe.routineAuthoring !== undefined && typeof safe.routineAuthoring !== "boolean") {
        return fail("invalid_field_type", "init.routineAuthoring must be boolean");
      }
      if (safe.crmLead !== undefined && typeof safe.crmLead !== "boolean") {
        return fail("invalid_field_type", "init.crmLead must be boolean");
      }
      const message: RemoteQueryInitMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "init",
        attemptId: safe.attemptId,
        persona: safe.persona,
        workspaceId: safe.workspaceId,
        userId: safe.userId,
        conversationId: safe.conversationId,
        cwd: safe.cwd,
        pluginPath: safe.pluginPath,
        systemPrompt: safe.systemPrompt,
        ...(safe.resumeSessionId !== undefined ? { resumeSessionId: safe.resumeSessionId } : {}),
        ...(safe.sessionId !== undefined ? { sessionId: safe.sessionId } : {}),
        ...(safe.routineAuthoring !== undefined ? { routineAuthoring: safe.routineAuthoring } : {}),
        ...(safe.crmLead !== undefined ? { crmLead: safe.crmLead } : {}),
      };
      return { ok: true, message };
    }
    case "user_message": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "turnId", "seq", "text"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.turnId) || !isFiniteNonNegativeInt(safe.seq) || typeof safe.text !== "string") {
        return fail("invalid_field_type", "Invalid user_message fields");
      }
      const message: RemoteQueryUserMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "user_message",
        turnId: safe.turnId,
        seq: safe.seq,
        text: safe.text,
      };
      return { ok: true, message };
    }
    case "approval_decision": {
      const unknownKey = checkAllowedKeys(safe, [
        "protocolVersion",
        "type",
        "requestId",
        "gateKind",
        "decision",
        "reason",
        "metadata",
      ]);
      if (unknownKey) return unknownKey;
      if (
        !isNonEmptyString(safe.requestId) ||
        !isOneOf(safe.gateKind, REMOTE_QUERY_GATE_KINDS) ||
        !isOneOf(safe.decision, REMOTE_QUERY_APPROVAL_DECISIONS)
      ) {
        return fail("invalid_field_type", "Invalid approval_decision fields");
      }
      if (safe.reason !== undefined && typeof safe.reason !== "string") {
        return fail("invalid_field_type", "approval_decision.reason must be string");
      }
      if (safe.metadata !== undefined && !isPlainRecord(safe.metadata)) {
        return fail("invalid_field_type", "approval_decision.metadata must be plain object");
      }
      const message: RemoteQueryApprovalDecisionMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "approval_decision",
        requestId: safe.requestId,
        gateKind: safe.gateKind,
        decision: safe.decision,
        ...(safe.reason !== undefined ? { reason: safe.reason } : {}),
        ...(safe.metadata !== undefined ? { metadata: safe.metadata } : {}),
      };
      return { ok: true, message };
    }
    case "tool_rpc_result": {
      const unknownKey = checkAllowedKeys(safe, [
        "protocolVersion",
        "type",
        "requestId",
        "ok",
        "result",
        "errorCode",
        "errorMessage",
        "isError",
      ]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.requestId) || typeof safe.ok !== "boolean") {
        return fail("invalid_field_type", "Invalid tool_rpc_result fields");
      }
      if (safe.errorCode !== undefined && typeof safe.errorCode !== "string") {
        return fail("invalid_field_type", "tool_rpc_result.errorCode must be string");
      }
      if (safe.errorMessage !== undefined && typeof safe.errorMessage !== "string") {
        return fail("invalid_field_type", "tool_rpc_result.errorMessage must be string");
      }
      if (safe.isError !== undefined && typeof safe.isError !== "boolean") {
        return fail("invalid_field_type", "tool_rpc_result.isError must be boolean");
      }
      const message: RemoteQueryToolRpcResultMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "tool_rpc_result",
        requestId: safe.requestId,
        ok: safe.ok,
        ...(safe.result !== undefined ? { result: safe.result } : {}),
        ...(safe.errorCode !== undefined ? { errorCode: safe.errorCode } : {}),
        ...(safe.errorMessage !== undefined ? { errorMessage: safe.errorMessage } : {}),
        ...(safe.isError !== undefined ? { isError: safe.isError } : {}),
      };
      return { ok: true, message };
    }
    case "ack_posture": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "bashAutonomous", "networkMode"]);
      if (unknownKey) return unknownKey;
      if (typeof safe.bashAutonomous !== "boolean" || !isOneOf(safe.networkMode, REMOTE_QUERY_NETWORK_MODES)) {
        return fail("invalid_field_type", "Invalid ack_posture fields");
      }
      const message: RemoteQueryAckPostureMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "ack_posture",
        bashAutonomous: safe.bashAutonomous,
        networkMode: safe.networkMode,
      };
      return { ok: true, message };
    }
    case "jwt_refresh": {
      const unknownKey = checkAllowedKeys(safe, [
        "protocolVersion",
        "type",
        "leaseEpoch",
        "refreshNonce",
        "expiresAt",
        "revoked",
      ]);
      if (unknownKey) return unknownKey;
      if (
        !isFiniteNonNegativeInt(safe.leaseEpoch) ||
        !isNonEmptyString(safe.refreshNonce) ||
        !isNonEmptyString(safe.expiresAt) ||
        typeof safe.revoked !== "boolean"
      ) {
        return fail("invalid_field_type", "Invalid jwt_refresh fields");
      }
      const message: RemoteQueryJwtRefreshMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "jwt_refresh",
        leaseEpoch: safe.leaseEpoch,
        refreshNonce: safe.refreshNonce,
        expiresAt: safe.expiresAt,
        revoked: safe.revoked,
      };
      return { ok: true, message };
    }
    case "interrupt": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "turnId", "seq", "reason"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.turnId) || !isFiniteNonNegativeInt(safe.seq) || !isNonEmptyString(safe.reason)) {
        return fail("invalid_field_type", "Invalid interrupt fields");
      }
      const message: RemoteQueryInterruptMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "interrupt",
        turnId: safe.turnId,
        seq: safe.seq,
        reason: safe.reason,
      };
      return { ok: true, message };
    }
    case "close": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "reason", "graceMs"]);
      if (unknownKey) return unknownKey;
      if (!isOneOf(safe.reason, REMOTE_QUERY_CLOSE_REASONS) || !isFiniteNonNegativeInt(safe.graceMs)) {
        return fail("invalid_field_type", "Invalid close fields");
      }
      const message: RemoteQueryCloseMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "close",
        reason: safe.reason,
        graceMs: safe.graceMs,
      };
      return { ok: true, message };
    }
    default: {
      const _exhaustive: never = safe.type;
      return fail("unknown_message_type", `Unhandled control message type: ${String(_exhaustive)}`);
    }
  }
}

/**
 * Parse and strictly validate an inbound or outbound executor-to-control wire frame,
 * returning a freshly cloned plain message object free of secrets and unknown fields.
 */
export function parseExecutorToControlMessage(input: unknown): ParseResult<ExecutorToControlMessage> {
  if (!isPlainRecord(input)) {
    return fail("invalid_payload", "Executor message must be a plain object");
  }
  const cloned = validateAndClone(input);
  if (!cloned.ok) return cloned;
  if (!isPlainRecord(cloned.value)) {
    return fail("invalid_payload", "Executor message must be a plain object");
  }
  const safe = cloned.value;

  if (safe.protocolVersion !== EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION) {
    return fail("invalid_protocol_version", "Invalid or missing protocolVersion");
  }
  if (!isOneOf(safe.type, EXECUTOR_TO_CONTROL_TYPES)) {
    return fail("unknown_message_type", "Unknown executor-to-control message type");
  }

  switch (safe.type) {
    case "sdk_message": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "turnId", "payload"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.turnId) || !isPlainRecord(safe.payload)) {
        return fail("invalid_field_type", "Invalid sdk_message fields");
      }
      const message: RemoteQuerySdkMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "sdk_message",
        turnId: safe.turnId,
        payload: safe.payload,
      };
      return { ok: true, message };
    }
    case "approval_request": {
      const unknownKey = checkAllowedKeys(safe, [
        "protocolVersion",
        "type",
        "requestId",
        "gateKind",
        "toolName",
        "summary",
        "deadlineMs",
      ]);
      if (unknownKey) return unknownKey;
      if (
        !isNonEmptyString(safe.requestId) ||
        !isOneOf(safe.gateKind, REMOTE_QUERY_GATE_KINDS) ||
        !isNonEmptyString(safe.toolName) ||
        !isNonEmptyString(safe.summary) ||
        !isFiniteNonNegativeInt(safe.deadlineMs)
      ) {
        return fail("invalid_field_type", "Invalid approval_request fields");
      }
      const message: RemoteQueryApprovalRequestMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "approval_request",
        requestId: safe.requestId,
        gateKind: safe.gateKind,
        toolName: safe.toolName,
        summary: safe.summary,
        deadlineMs: safe.deadlineMs,
      };
      return { ok: true, message };
    }
    case "tool_rpc": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "requestId", "toolName", "args"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.requestId) || !isNonEmptyString(safe.toolName) || !isPlainRecord(safe.args)) {
        return fail("invalid_field_type", "Invalid tool_rpc fields");
      }
      const message: RemoteQueryToolRpcMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "tool_rpc",
        requestId: safe.requestId,
        toolName: safe.toolName,
        args: safe.args,
      };
      return { ok: true, message };
    }
    case "telemetry": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "event", "metrics"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.event) || !isPlainRecord(safe.metrics)) {
        return fail("invalid_field_type", "Invalid telemetry fields");
      }
      const message: RemoteQueryTelemetryMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "telemetry",
        event: safe.event,
        metrics: safe.metrics,
      };
      return { ok: true, message };
    }
    case "session_id": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "sdkSessionId"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.sdkSessionId)) {
        return fail("invalid_field_type", "Invalid session_id fields");
      }
      const message: RemoteQuerySessionIdMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "session_id",
        sdkSessionId: safe.sdkSessionId,
      };
      return { ok: true, message };
    }
    case "fatal": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "code", "message"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(safe.code) || !isNonEmptyString(safe.message)) {
        return fail("invalid_field_type", "Invalid fatal fields");
      }
      const message: RemoteQueryFatalMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "fatal",
        code: safe.code,
        message: safe.message,
      };
      return { ok: true, message };
    }
    case "exit": {
      const unknownKey = checkAllowedKeys(safe, ["protocolVersion", "type", "exitCode", "signal"]);
      if (unknownKey) return unknownKey;
      if (
        typeof safe.exitCode !== "number" ||
        !Number.isInteger(safe.exitCode) ||
        (safe.signal !== null && !isNonEmptyString(safe.signal))
      ) {
        return fail("invalid_field_type", "Invalid exit fields");
      }
      const message: RemoteQueryExitMessage = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "exit",
        exitCode: safe.exitCode,
        signal: safe.signal,
      };
      return { ok: true, message };
    }
    default: {
      const _exhaustive: never = safe.type;
      return fail("unknown_message_type", `Unhandled executor message type: ${String(_exhaustive)}`);
    }
  }
}

/**
 * Validate and serialize a control-to-executor wire frame into canonical JSON,
 * failing closed on secrets, unknown fields, or non-JSON values.
 */
export function serializeControlToExecutorMessage(message: ControlToExecutorMessage): SerializeResult {
  const checked = parseControlToExecutorMessage(message);
  if (!checked.ok) return checked;
  return { ok: true, json: JSON.stringify(checked.message) };
}

/**
 * Validate and serialize an executor-to-control wire frame into canonical JSON,
 * failing closed on secrets, unknown fields, or non-JSON values.
 */
export function serializeExecutorToControlMessage(message: ExecutorToControlMessage): SerializeResult {
  const checked = parseExecutorToControlMessage(message);
  if (!checked.ok) return checked;
  return { ok: true, json: JSON.stringify(checked.message) };
}

export type QueryFactoryInitProjectionInput = {
  readonly attemptId: string;
  readonly persona: RemoteQueryPersona;
  readonly workspaceId: string;
  readonly userId: string;
  readonly conversationId: string;
  readonly cwd: string;
  readonly pluginPath: string;
  readonly systemPrompt: string;
  readonly resumeSessionId?: string;
  readonly sessionId?: string | null;
  readonly routineAuthoring?: boolean;
  readonly crmLead?: boolean;
  readonly [closureOrExtra: string]: unknown;
};

/**
 * Project a control-plane `QueryFactoryArgs`-like object onto a strictly
 * serializable `RemoteQueryInitMessage`, dropping non-serializable callbacks
 * and closure sinks (`setDelegationContext`, `setBashAutonomous`, `setAuthScheme`,
 * `setReplayContext`, `onResumeDropped`).
 */
export function toRemoteQueryInitPayload(
  input: QueryFactoryInitProjectionInput,
): ParseResult<RemoteQueryInitMessage> {
  if (!isPlainRecord(input)) {
    return fail("invalid_payload", "Projection input must be a plain object");
  }
  const candidate: Record<string, unknown> = {
    protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
    type: "init",
    attemptId: input.attemptId,
    persona: input.persona,
    workspaceId: input.workspaceId,
    userId: input.userId,
    conversationId: input.conversationId,
    cwd: input.cwd,
    pluginPath: input.pluginPath,
    systemPrompt: input.systemPrompt,
  };
  if (input.resumeSessionId !== undefined) candidate.resumeSessionId = input.resumeSessionId;
  if (input.sessionId !== undefined) candidate.sessionId = input.sessionId;
  if (input.routineAuthoring !== undefined) candidate.routineAuthoring = input.routineAuthoring;
  if (input.crmLead !== undefined) candidate.crmLead = input.crmLead;

  const parsed = parseControlToExecutorMessage(candidate);
  if (!parsed.ok) return parsed;
  if (parsed.message.type !== "init") {
    return fail("invalid_payload", "Expected init message");
  }
  return { ok: true, message: parsed.message };
}
