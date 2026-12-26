/**
 * Stage 0 Spike S4 (#9846) — Runtime-neutral RemoteQuery wire protocol schemas,
 * constants, transport interface, shared Query-stub helper, and typed errors.
 *
 * Transport-neutral core: imports ONLY `zod/v4` and type-only `@anthropic-ai/claude-agent-sdk`
 * (enforced by Guard 1 in `boundary-guard.test.ts`). Zero `node:net`, `node:tls`,
 * `node:child_process`, `@grpc/*`, `lib/supabase/*`, or `server/*` imports.
 */
import type { Query, SDKMessage, SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod/v4";

export const PROTOCOL_VERSION = 1 as const;
export const MAX_FRAME_BYTES = 4 * 1024 * 1024; // 4 MiB hard cap (CTO ruling T2)
export const INITIAL_CREDIT_FRAMES = 64;
export const INITIAL_CREDIT_BYTES = 4 * 1024 * 1024; // 4 MiB credit window
export const MAX_PENDING_APPROVALS = 16;
export const MAX_TOTAL_APPROVAL_REQUESTS = 1_024;
export const MIN_APPROVAL_TIMEOUT_MS = 1_000;
export const MAX_APPROVAL_TIMEOUT_MS = 300_000;

export const ApprovalKindSchema = z.enum(["review", "autonomous_disclosure", "durable_approval"]);
export type ApprovalKind = z.infer<typeof ApprovalKindSchema>;

export const WorkspaceModeNameSchema = z.enum(["command_center", "support"]);
export type WorkspaceModeName = z.infer<typeof WorkspaceModeNameSchema>;

export const FatalCodeSchema = z.enum([
  "auth_failed",
  "version_mismatch",
  "protocol_error",
  "stale_resume",
  "runtime_auth_denied_jti",
  "sdk_error",
  "internal_error",
]);
export type FatalCode = z.infer<typeof FatalCodeSchema>;

export const ExitReasonSchema = z.enum([
  "completed",
  "closed",
  "drained",
  "sigterm",
  "fatal",
]);
export type ExitReason = z.infer<typeof ExitReasonSchema>;

export const SdkHygieneSchema = z.strictObject({
  settingSources: z.tuple([]),
  claudeConfigDir: z.string().min(1),
  disableAutoMemory: z.literal("1"),
  fineGrainedToolStreaming: z.literal("1"),
  byteStreamIdleTimeoutMs: z.literal("180000"),
  allowedTools: z.array(z.string().min(1)).max(128),
  disallowedTools: z.array(z.string().min(1)).max(128),
});
export type SdkHygiene = z.infer<typeof SdkHygieneSchema>;

export const RemoteQueryInitPayloadSchema = z.strictObject({
  sessionId: z.string().min(1),
  conversationId: z.string().min(1),
  persona: WorkspaceModeNameSchema,
  workspaceId: z.string().min(1),
  resolvedCwd: z.string().min(1),
  systemPrompt: z.string(),
  resumeSessionId: z.string().min(1).optional(),
  credentialHandle: z.string().min(1),
  authScheme: z.enum(["api_key", "oauth_token"]),
  bashAutonomous: z.boolean(),
  autonomousAckAtMs: z.number().finite().positive().nullable(),
  sdkHygiene: SdkHygieneSchema,
  initialCreditFrames: z.number().int().min(1).max(INITIAL_CREDIT_FRAMES),
  initialCreditBytes: z.number().int().min(1024).max(INITIAL_CREDIT_BYTES),
  /** Spike-only deterministic scenario hook (stripped when promoted to Stage 1). */
  scenario: z.string().min(1).optional(),
  /** Spike-only scenario parameters (stripped when promoted to Stage 1). */
  scenarioConfig: z.record(z.string(), z.unknown()).optional(),
});
export type RemoteQueryInitPayload = z.infer<typeof RemoteQueryInitPayloadSchema>;

// ---------------------------------------------------------------------------
// Parent -> Executor frames (z.strictObject)
// ---------------------------------------------------------------------------

export const ClaimFrameSchema = z.strictObject({
  type: z.literal("claim"),
  protocolVersion: z.number().int().positive(),
  sessionId: z.string().min(1),
  secret: z.string().min(1).max(512),
});

export const InitFrameSchema = z.strictObject({
  type: z.literal("init"),
  payload: RemoteQueryInitPayloadSchema,
});

export const UserMessageFrameSchema = z.strictObject({
  type: z.literal("user_message"),
  seq: z.number().int().nonnegative(),
  message: z.record(z.string(), z.unknown()),
});

export const InputEofFrameSchema = z.strictObject({
  type: z.literal("input_eof"),
});

export const ApprovalDecisionFrameSchema = z.strictObject({
  type: z.literal("approval_decision"),
  requestId: z.string().min(1).max(128),
  kind: ApprovalKindSchema,
  decision: z.enum(["allow", "deny"]),
  selectedOption: z.string().max(256).optional(),
  grantPrefix: z.string().min(1).max(256).optional(),
  ackPostureMs: z.number().finite().positive().optional(),
  reason: z.string().max(512).optional(),
});

export const AckPostureFrameSchema = z.strictObject({
  type: z.literal("ack_posture"),
  ackPostureMs: z.number().finite().positive(),
});

export const EgressStateFrameSchema = z.strictObject({
  type: z.literal("egress_state"),
  epoch: z.number().int().nonnegative(),
  chainLive: z.boolean(),
  revoked: z.boolean(),
  reason: z.string().max(256).optional(),
});

export const CreditFrameSchema = z.strictObject({
  type: z.literal("credit"),
  addFrames: z.number().int().positive().max(INITIAL_CREDIT_FRAMES),
  addBytes: z.number().int().positive().max(INITIAL_CREDIT_BYTES),
});

export const DrainFrameSchema = z.strictObject({
  type: z.literal("drain"),
  graceMs: z.number().int().min(10).max(60_000),
});

export const CloseFrameSchema = z.strictObject({
  type: z.literal("close"),
  reason: z.string().max(128).optional(),
});

export const ParentToExecutorFrameSchema = z.discriminatedUnion("type", [
  ClaimFrameSchema,
  InitFrameSchema,
  UserMessageFrameSchema,
  InputEofFrameSchema,
  ApprovalDecisionFrameSchema,
  AckPostureFrameSchema,
  EgressStateFrameSchema,
  CreditFrameSchema,
  DrainFrameSchema,
  CloseFrameSchema,
]);
export type ParentToExecutorFrame = z.infer<typeof ParentToExecutorFrameSchema>;

// ---------------------------------------------------------------------------
// Executor -> Parent frames (z.strictObject)
// Executor frames NEVER carry userId, workspaceId, conversationId, or ack_posture.
// ---------------------------------------------------------------------------

export const ClaimAckFrameSchema = z.strictObject({
  type: z.literal("claim_ack"),
  protocolVersion: z.literal(PROTOCOL_VERSION),
  workerPid: z.number().int().positive(),
});

export const ReadyFrameSchema = z.strictObject({
  type: z.literal("ready"),
  authContext: z.strictObject({
    runner: z.enum(["legacy", "cc-soleur-go"]),
    credential_scheme: z.enum(["api_key", "oauth_token", "unknown"]),
    auth_env_present: z.enum(["true", "false", "unknown"]),
    seccomp_artifact: z.enum(["base", "unixdeny", "unknown"]),
    has_egress: z.enum(["true", "false", "unknown"]),
    sandbox: z.enum(["on", "off", "unknown"]),
    outer_wrap: z.enum(["true", "false", "unknown"]),
  }),
  hygieneVerified: z.strictObject({
    settingSourcesCount: z.literal(0),
    claudeConfigDir: z.string().min(1),
    disableAutoMemory: z.literal("1"),
    fineGrainedToolStreaming: z.literal("1"),
    byteStreamIdleTimeoutMs: z.literal("180000"),
    cwd: z.string().min(1),
    allowedToolsCount: z.number().int().nonnegative(),
    disallowedToolsCount: z.number().int().nonnegative(),
  }),
});

export const SdkMessageFrameSchema = z.strictObject({
  type: z.literal("sdk_message"),
  seq: z.number().int().nonnegative(),
  message: z.object({ type: z.string().min(1) }).catchall(z.unknown()),
});

export const ApprovalRequestFrameSchema = z.strictObject({
  type: z.literal("approval_request"),
  requestId: z.string().min(1).max(128),
  kind: ApprovalKindSchema,
  toolName: z.string().min(1).max(128),
  command: z.string().max(4096).optional(),
  summary: z.string().max(1024),
  options: z.array(z.string().min(1).max(256)).min(1).max(16),
  timeoutMs: z.number().finite().positive(),
});

export const ApprovalCancelFrameSchema = z.strictObject({
  type: z.literal("approval_cancel"),
  requestId: z.string().min(1).max(128),
  reason: z.string().min(1).max(256),
});

export const FatalFrameSchema = z.strictObject({
  type: z.literal("fatal"),
  code: FatalCodeSchema,
  message: z.string().min(1).max(2048),
});

export const ExitFrameSchema = z.strictObject({
  type: z.literal("exit"),
  code: z.number().int(),
  reason: ExitReasonSchema,
});

export const ExecutorToParentFrameSchema = z.discriminatedUnion("type", [
  ClaimAckFrameSchema,
  ReadyFrameSchema,
  SdkMessageFrameSchema,
  ApprovalRequestFrameSchema,
  ApprovalCancelFrameSchema,
  FatalFrameSchema,
  ExitFrameSchema,
]);
export type ExecutorToParentFrame = z.infer<typeof ExecutorToParentFrameSchema>;

export type ApprovalRequestFrame = z.infer<typeof ApprovalRequestFrameSchema>;
export type ApprovalDecisionFrame = z.infer<typeof ApprovalDecisionFrameSchema>;
export type ReadyFrame = z.infer<typeof ReadyFrameSchema>;
export type FatalFrame = z.infer<typeof FatalFrameSchema>;
export type ExitFrame = z.infer<typeof ExitFrameSchema>;

// ---------------------------------------------------------------------------
// Transport interface (runtime-neutral duplex abstraction)
// ---------------------------------------------------------------------------

export interface TransportExitInfo {
  code: number | null;
  signal: string | null;
}

export interface RemoteQueryTransport {
  readonly kind: "socketpair" | "mtls";
  send(frame: ParentToExecutorFrame): Promise<void>;
  onFrame(handler: (frame: ExecutorToParentFrame, byteLength: number) => void): void;
  onError(handler: (err: Error) => void): void;
  onClose(handler: () => void): void;
  onChildExit?(handler: (info: TransportExitInfo) => void): void;
  signalChild?(signal: "SIGTERM" | "SIGKILL"): void;
  destroy(): void;
}

// ---------------------------------------------------------------------------
// Typed errors
// ---------------------------------------------------------------------------

export class ProtocolFrameError extends Error {
  public readonly code:
    | "zero_length"
    | "frame_too_large"
    | "invalid_utf8"
    | "invalid_json"
    | "schema_invalid"
    | "truncated_eof"
    | "buffer_overflow";

  constructor(
    code:
      | "zero_length"
      | "frame_too_large"
      | "invalid_utf8"
      | "invalid_json"
      | "schema_invalid"
      | "truncated_eof"
      | "buffer_overflow",
    message: string,
  ) {
    super(message);
    this.name = "ProtocolFrameError";
    this.code = code;
  }
}

export class ProtocolBackpressureViolationError extends Error {
  public readonly queuedFrames: number;
  public readonly queuedBytes: number;

  constructor(queuedFrames: number, queuedBytes: number, message: string) {
    super(message);
    this.name = "ProtocolBackpressureViolationError";
    this.queuedFrames = queuedFrames;
    this.queuedBytes = queuedBytes;
  }
}

export class RemoteQueryCliExitError extends Error {
  public readonly exitCode: number | null;
  public readonly signal: string | null;

  constructor(message: string, exitCode: number | null = null, signal: string | null = null) {
    super(message);
    this.name = "RemoteQueryCliExitError";
    this.exitCode = exitCode;
    this.signal = signal;
  }
}

export class RemoteQueryUnsupportedMethodError extends Error {
  public readonly methodName: string;

  constructor(methodName: string) {
    super(`RemoteQuery does not support SDK control method '${methodName}' in S4 prototype`);
    this.name = "RemoteQueryUnsupportedMethodError";
    this.methodName = methodName;
  }
}

function unsupportedSdkMethod(methodName: string): () => Promise<never> {
  return async (): Promise<never> => {
    throw new RemoteQueryUnsupportedMethodError(methodName);
  };
}

/**
 * Attach the 29 unused SDK `Query` control methods plus `close()` onto an `AsyncGenerator`,
 * returning a non-frozen `Query` (`satisfies Query`, zero `as any`) compatible with `tapAgentAuthFailure`.
 */
export function attachUnsupportedQueryMethods(
  gen: AsyncGenerator<SDKMessage, void>,
  close: () => void,
): Query {
  return Object.assign(gen, {
    interrupt: unsupportedSdkMethod("interrupt"),
    setPermissionMode: unsupportedSdkMethod("setPermissionMode"),
    setMcpPermissionModeOverride: unsupportedSdkMethod("setMcpPermissionModeOverride"),
    setModel: unsupportedSdkMethod("setModel"),
    setMaxThinkingTokens: unsupportedSdkMethod("setMaxThinkingTokens"),
    applyFlagSettings: unsupportedSdkMethod("applyFlagSettings"),
    updateSettings: unsupportedSdkMethod("updateSettings"),
    initializationResult: unsupportedSdkMethod("initializationResult"),
    reinitialize: unsupportedSdkMethod("reinitialize"),
    supportedCommands: unsupportedSdkMethod("supportedCommands"),
    supportedModels: unsupportedSdkMethod("supportedModels"),
    supportedAgents: unsupportedSdkMethod("supportedAgents"),
    mcpServerStatus: unsupportedSdkMethod("mcpServerStatus"),
    getContextUsage: unsupportedSdkMethod("getContextUsage"),
    usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET: unsupportedSdkMethod(
      "usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET",
    ),
    readFile: unsupportedSdkMethod("readFile"),
    reloadPlugins: unsupportedSdkMethod("reloadPlugins"),
    reloadSkills: unsupportedSdkMethod("reloadSkills"),
    reloadOutputStyles: unsupportedSdkMethod("reloadOutputStyles"),
    accountInfo: unsupportedSdkMethod("accountInfo"),
    rewindFiles: unsupportedSdkMethod("rewindFiles"),
    seedReadState: unsupportedSdkMethod("seedReadState"),
    reconnectMcpServer: unsupportedSdkMethod("reconnectMcpServer"),
    toggleMcpServer: unsupportedSdkMethod("toggleMcpServer"),
    readMcpResource: unsupportedSdkMethod("readMcpResource"),
    setMcpServers: unsupportedSdkMethod("setMcpServers"),
    streamInput: unsupportedSdkMethod("streamInput"),
    stopTask: unsupportedSdkMethod("stopTask"),
    backgroundTasks: unsupportedSdkMethod("backgroundTasks"),
    close,
  }) satisfies Query;
}

export type SdkWireMessage = SDKMessage;
export type SdkWireUserMessage = SDKUserMessage;
