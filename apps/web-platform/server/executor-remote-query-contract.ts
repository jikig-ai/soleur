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

const FORBIDDEN_SECRET_NORMALIZED_KEYS = new Set([
  "openrouterapikey",
  "anthropicapikey",
  "openaiapikey",
  "supabaseservicerolekey",
  "opencodebrokerencryptionkey",
  "byokencryptionkey",
  "claudecodeoauthtoken",
  "ghtoken",
  "githubtoken",
  "gitinstallationtoken",
  "customergithubappprivatekey",
  "ghappdriftguardprivatekeyb64",
  "proxyhellohmackey",
  "proxytlskey",
  "privacyhmacsecret",
  "inngestsigningkey",
  "inngesteventkey",
  "inngestmanualtriggersecret",
  "emailhashpepper",
  "sentryuseridpepper",
  "sentrytagpepper",
  "sentryauthtoken",
  "sentryissuerwtoken",
  "dopplertoken",
  "stripesecretkey",
  "stripewebhooksecret",
  "supabasemgmtapitoken",
  "vapidprivatekey",
  "awsaccesskeyid",
  "awssecretaccesskey",
  "googleapplicationcredentials",
  "cloudflareapitoken",
  "hetznerapitoken",
  "resendapikey",
  "xbearertoken",
  "linkedinaccesstoken",
  "blueskyapppassword",
  "apikey",
  "xapikey",
  "accesstoken",
  "refreshtoken",
  "bearertoken",
  "capabilitytoken",
  "servicerolekey",
  "brokerencryptionkey",
  "encryptionkey",
  "privatekey",
  "clientsecret",
  "secret",
  "password",
  "authorization",
  "proxyauthorization",
  "cookie",
  "bearer",
  "jwt",
]);

const FORBIDDEN_SECRET_KEY_PATTERN =
  /(?:api_?key|service_?role_?key|encryption_?key|private_?key|signing_?key|client_?secret|access_?token|refresh_?token|bearer_?token|oauth_?token|capability_?token|webhook_?secret|hmac_?secret|hash_?pepper|userid_?pepper|app_?password)/i;

const FORBIDDEN_SECRET_VALUE_PATTERNS: readonly RegExp[] = Object.freeze([
  /\bsk-or-v1-[A-Za-z0-9_-]{12,}/,
  /\bsk-ant-[A-Za-z0-9_-]{12,}/,
  /\bgh[pousr]_[A-Za-z0-9]{16,}/,
  /\bgithub_pat_[A-Za-z0-9_]{20,}/,
  /\bsbp_[A-Za-z0-9]{16,}/,
  /\bsb_secret_[A-Za-z0-9_-]{12,}/,
  /\bdp\.st\.[A-Za-z0-9._-]{12,}/,
  /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----/,
]);

function normalizeKey(key: string): string {
  return key.toLowerCase().replace(/[^a-z0-9]/g, "");
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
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

/**
 * Recursively verify that a wire payload contains no prototype-pollution keys,
 * cycles, excessive nesting, forbidden secret key names, or secret value prefixes.
 * Benign telemetry keys such as `input_tokens`, `output_tokens`, and `tokenUsage` pass.
 */
export function assertNoForbiddenSecretFields(value: unknown): SecretCheckResult {
  const seen = new WeakSet<object>();

  function walk(node: unknown, path: string, depth: number): SecretCheckResult {
    if (depth > MAX_WIRE_TRAVERSAL_DEPTH) {
      return fail("max_depth_exceeded", `Payload exceeded max depth ${MAX_WIRE_TRAVERSAL_DEPTH} at ${path}`);
    }
    if (typeof node === "string") {
      for (const re of FORBIDDEN_SECRET_VALUE_PATTERNS) {
        if (re.test(node)) {
          return fail("forbidden_secret_value", `Forbidden secret value pattern detected at ${path}`);
        }
      }
      return { ok: true };
    }
    if (typeof node !== "object" || node === null) {
      return { ok: true };
    }
    if (seen.has(node)) {
      return fail("cyclic_payload", `Cyclic reference detected at ${path}`);
    }
    seen.add(node);

    if (Array.isArray(node)) {
      for (let i = 0; i < node.length; i += 1) {
        const res = walk(node[i], `${path}[${i}]`, depth + 1);
        if (!res.ok) return res;
      }
      return { ok: true };
    }

    for (const key of Object.keys(node)) {
      if (FORBIDDEN_PROTOTYPE_KEYS.has(key)) {
        return fail("forbidden_prototype_key", `Forbidden prototype key at ${path}.${key}`);
      }
      const norm = normalizeKey(key);
      if (FORBIDDEN_SECRET_NORMALIZED_KEYS.has(norm) || FORBIDDEN_SECRET_KEY_PATTERN.test(key)) {
        return fail("forbidden_secret_field", `Forbidden secret field name at ${path}.${key}`);
      }
      const res = walk((node as Record<string, unknown>)[key], `${path}.${key}`, depth + 1);
      if (!res.ok) return res;
    }
    return { ok: true };
  }

  return walk(value, "$", 0);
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

export function parseControlToExecutorMessage(input: unknown): ParseResult<ControlToExecutorMessage> {
  if (!isPlainRecord(input)) {
    return fail("invalid_payload", "Control message must be a plain object");
  }
  const secretCheck = assertNoForbiddenSecretFields(input);
  if (!secretCheck.ok) return secretCheck;

  if (input.protocolVersion !== EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION) {
    return fail("invalid_protocol_version", "Invalid or missing protocolVersion");
  }
  if (!isOneOf(input.type, CONTROL_TO_EXECUTOR_TYPES)) {
    return fail("unknown_message_type", "Unknown control-to-executor message type");
  }

  switch (input.type) {
    case "init": {
      const unknownKey = checkAllowedKeys(input, [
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
      if (!isNonEmptyString(input.attemptId) || !ATTEMPT_ID_PATTERN.test(input.attemptId)) {
        return fail("invalid_field_type", "init.attemptId must match attempt id pattern");
      }
      if (!isOneOf(input.persona, REMOTE_QUERY_PERSONAS)) {
        return fail("missing_field", "init.persona is required and must be command_center or support");
      }
      for (const req of ["workspaceId", "userId", "conversationId", "cwd", "pluginPath", "systemPrompt"] as const) {
        if (!isNonEmptyString(input[req])) {
          return fail("missing_field", `init.${req} must be a non-empty string`);
        }
      }
      if (input.resumeSessionId !== undefined && !isNonEmptyString(input.resumeSessionId)) {
        return fail("invalid_field_type", "init.resumeSessionId must be a non-empty string");
      }
      if (input.sessionId !== undefined && input.sessionId !== null && !isNonEmptyString(input.sessionId)) {
        return fail("invalid_field_type", "init.sessionId must be string or null");
      }
      if (input.routineAuthoring !== undefined && typeof input.routineAuthoring !== "boolean") {
        return fail("invalid_field_type", "init.routineAuthoring must be boolean");
      }
      if (input.crmLead !== undefined && typeof input.crmLead !== "boolean") {
        return fail("invalid_field_type", "init.crmLead must be boolean");
      }
      return { ok: true, message: input as RemoteQueryInitMessage };
    }
    case "user_message": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "turnId", "seq", "text"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.turnId) || !isFiniteNonNegativeInt(input.seq) || typeof input.text !== "string") {
        return fail("invalid_field_type", "Invalid user_message fields");
      }
      return { ok: true, message: input as RemoteQueryUserMessage };
    }
    case "approval_decision": {
      const unknownKey = checkAllowedKeys(input, [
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
        !isNonEmptyString(input.requestId) ||
        !isOneOf(input.gateKind, REMOTE_QUERY_GATE_KINDS) ||
        !isOneOf(input.decision, REMOTE_QUERY_APPROVAL_DECISIONS)
      ) {
        return fail("invalid_field_type", "Invalid approval_decision fields");
      }
      if (input.reason !== undefined && typeof input.reason !== "string") {
        return fail("invalid_field_type", "approval_decision.reason must be string");
      }
      if (input.metadata !== undefined && !isPlainRecord(input.metadata)) {
        return fail("invalid_field_type", "approval_decision.metadata must be plain object");
      }
      return { ok: true, message: input as RemoteQueryApprovalDecisionMessage };
    }
    case "tool_rpc_result": {
      const unknownKey = checkAllowedKeys(input, [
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
      if (!isNonEmptyString(input.requestId) || typeof input.ok !== "boolean") {
        return fail("invalid_field_type", "Invalid tool_rpc_result fields");
      }
      return { ok: true, message: input as RemoteQueryToolRpcResultMessage };
    }
    case "ack_posture": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "bashAutonomous", "networkMode"]);
      if (unknownKey) return unknownKey;
      if (typeof input.bashAutonomous !== "boolean" || !isOneOf(input.networkMode, REMOTE_QUERY_NETWORK_MODES)) {
        return fail("invalid_field_type", "Invalid ack_posture fields");
      }
      return { ok: true, message: input as RemoteQueryAckPostureMessage };
    }
    case "jwt_refresh": {
      const unknownKey = checkAllowedKeys(input, [
        "protocolVersion",
        "type",
        "leaseEpoch",
        "refreshNonce",
        "expiresAt",
        "revoked",
      ]);
      if (unknownKey) return unknownKey;
      if (
        !isFiniteNonNegativeInt(input.leaseEpoch) ||
        !isNonEmptyString(input.refreshNonce) ||
        !isNonEmptyString(input.expiresAt) ||
        typeof input.revoked !== "boolean"
      ) {
        return fail("invalid_field_type", "Invalid jwt_refresh fields");
      }
      return { ok: true, message: input as RemoteQueryJwtRefreshMessage };
    }
    case "interrupt": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "turnId", "seq", "reason"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.turnId) || !isFiniteNonNegativeInt(input.seq) || !isNonEmptyString(input.reason)) {
        return fail("invalid_field_type", "Invalid interrupt fields");
      }
      return { ok: true, message: input as RemoteQueryInterruptMessage };
    }
    case "close": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "reason", "graceMs"]);
      if (unknownKey) return unknownKey;
      if (!isOneOf(input.reason, REMOTE_QUERY_CLOSE_REASONS) || !isFiniteNonNegativeInt(input.graceMs)) {
        return fail("invalid_field_type", "Invalid close fields");
      }
      return { ok: true, message: input as RemoteQueryCloseMessage };
    }
    default: {
      const _exhaustive: never = input.type;
      return fail("unknown_message_type", `Unhandled control message type: ${String(_exhaustive)}`);
    }
  }
}

export function parseExecutorToControlMessage(input: unknown): ParseResult<ExecutorToControlMessage> {
  if (!isPlainRecord(input)) {
    return fail("invalid_payload", "Executor message must be a plain object");
  }
  const secretCheck = assertNoForbiddenSecretFields(input);
  if (!secretCheck.ok) return secretCheck;

  if (input.protocolVersion !== EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION) {
    return fail("invalid_protocol_version", "Invalid or missing protocolVersion");
  }
  if (!isOneOf(input.type, EXECUTOR_TO_CONTROL_TYPES)) {
    return fail("unknown_message_type", "Unknown executor-to-control message type");
  }

  switch (input.type) {
    case "sdk_message": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "turnId", "payload"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.turnId) || !isPlainRecord(input.payload)) {
        return fail("invalid_field_type", "Invalid sdk_message fields");
      }
      return { ok: true, message: input as RemoteQuerySdkMessage };
    }
    case "approval_request": {
      const unknownKey = checkAllowedKeys(input, [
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
        !isNonEmptyString(input.requestId) ||
        !isOneOf(input.gateKind, REMOTE_QUERY_GATE_KINDS) ||
        !isNonEmptyString(input.toolName) ||
        !isNonEmptyString(input.summary) ||
        !isFiniteNonNegativeInt(input.deadlineMs)
      ) {
        return fail("invalid_field_type", "Invalid approval_request fields");
      }
      return { ok: true, message: input as RemoteQueryApprovalRequestMessage };
    }
    case "tool_rpc": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "requestId", "toolName", "args"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.requestId) || !isNonEmptyString(input.toolName) || !isPlainRecord(input.args)) {
        return fail("invalid_field_type", "Invalid tool_rpc fields");
      }
      return { ok: true, message: input as RemoteQueryToolRpcMessage };
    }
    case "telemetry": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "event", "metrics"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.event) || !isPlainRecord(input.metrics)) {
        return fail("invalid_field_type", "Invalid telemetry fields");
      }
      return { ok: true, message: input as RemoteQueryTelemetryMessage };
    }
    case "session_id": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "sdkSessionId"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.sdkSessionId)) {
        return fail("invalid_field_type", "Invalid session_id fields");
      }
      return { ok: true, message: input as RemoteQuerySessionIdMessage };
    }
    case "fatal": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "code", "message"]);
      if (unknownKey) return unknownKey;
      if (!isNonEmptyString(input.code) || !isNonEmptyString(input.message)) {
        return fail("invalid_field_type", "Invalid fatal fields");
      }
      return { ok: true, message: input as RemoteQueryFatalMessage };
    }
    case "exit": {
      const unknownKey = checkAllowedKeys(input, ["protocolVersion", "type", "exitCode", "signal"]);
      if (unknownKey) return unknownKey;
      if (
        typeof input.exitCode !== "number" ||
        !Number.isInteger(input.exitCode) ||
        (input.signal !== null && !isNonEmptyString(input.signal))
      ) {
        return fail("invalid_field_type", "Invalid exit fields");
      }
      return { ok: true, message: input as RemoteQueryExitMessage };
    }
    default: {
      const _exhaustive: never = input.type;
      return fail("unknown_message_type", `Unhandled executor message type: ${String(_exhaustive)}`);
    }
  }
}

export function serializeControlToExecutorMessage(message: ControlToExecutorMessage): SerializeResult {
  const checked = parseControlToExecutorMessage(message);
  if (!checked.ok) return checked;
  return { ok: true, json: JSON.stringify(checked.message) };
}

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
