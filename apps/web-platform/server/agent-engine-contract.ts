/** Web execution contract. Plugin invocation harnesses have a separate registry.
 * Native protocol types and credentials stay inside adapters and their leases.
 */
import type { OpencodeRouteDenyReason, OpencodeRouteEligibility } from "./opencode-route-config";
export type AgentEngineId = string;
export const DEFAULT_AGENT_ENGINE_ID = "claude-code" as const;
export type EngineCapability =
  | "streaming" | "approvals" | "platform-tools" | "continuation"
  | "cancellation" | "attachments" | "workspace" | "usage" | "artifacts";
export type CapabilityStatus = "unsupported" | "supported" | "verified";
export type EngineDataClass = "synthetic" | "customer";

export interface EngineQualification {
  authMode: string;
  adapterVersion: string;
  workflow: string;
  dataClass: EngineDataClass;
  expiresAt: number;
  evidenceRef: string;
  capabilities: Partial<Record<EngineCapability, CapabilityStatus>>;
}

export interface EngineDefinition {
  id: AgentEngineId;
  version: string;
  transport: "local" | "remote";
  enabledForNewRuns: boolean;
  enabledForExistingRuns: boolean;
  /** Allows owner configuration while execution remains policy-gated. */
  settingsSelectable?: boolean;
  authModes: string[];
  qualifications: EngineQualification[];
}

/** Evaluation context for `routeEligibility` rows (#14222): the derived
 *  facts + data class the rows were computed under, sufficient to
 *  reproduce them. Booleans/enum only. */
export interface OpencodeEligibilityContext {
  euTenant: boolean;
  capWithinLimit: boolean;
  dataClass: "synthetic" | "customer";
}

/** Safe settings projection; qualifications and provider internals stay server-side. */
export type EngineSettingsMetadata = Pick<
  EngineDefinition,
  "id" | "version" | "transport" | "authModes" | "enabledForNewRuns" | "enabledForExistingRuns" | "settingsSelectable"
> & {
  rolloutEnabled?: boolean;
  /** Engine-level deny summary (#14222): emitted ONLY when zero routes are
   *  eligible (or derivation failed — scoped to the OpenCode row, #14224). */
  eligibilityDenyReason?: OpencodeRouteDenyReason | "derivation_failed";
  /** #14188 Phase 6/#14222: per-route OpenCode eligibility, reusing the
   *  route-config row type (no widened bare strings at this boundary). */
  routeEligibility?: readonly OpencodeRouteEligibility[];
  routeEligibilityContext?: OpencodeEligibilityContext;
};

/** Constructed by shared policy from authenticated context and persisted state;
 * never from a client-provided dispatch configuration.
 */
export interface EngineSelection {
  engineId: AgentEngineId;
  authMode: string;
  operation: "new-run" | "existing-run";
  workflow: string;
  dataClass: EngineDataClass;
  requiredCapabilities: readonly EngineCapability[];
  now: number;
}

export type EngineExecution =
  | { kind: "conversation"; conversationId: string }
  | { kind: "routine"; routineId: string; routineRunId: string };

/** Non-secret durable record; a default change never rewrites this binding. */
export interface EngineBinding {
  workspaceId: string;
  execution: EngineExecution;
  engineId: AgentEngineId;
  authMode: string;
  /** Persisted fence against credentials selected from an obsolete auth binding. */
  authModeGeneration?: number;
  adapterVersion: string;
  boundAt: string;
}

export type EngineRunStatus =
  | "queued" | "running" | "waiting" | "cancel_requested"
  | "completed" | "failed" | "cancelled";

export interface NativeSessionReference {
  /** Opaque resume handle, never logged or rendered. */
  resumeHandle: string;
  /** Native live-session identity may differ from the resume handle. */
  sessionId: string | null;
}

export interface EngineUsage {
  native: { unit: string; value: number }[];
  cost:
    | { provenance: "reported" | "estimated"; amount: number; currency: string }
    | { provenance: "unavailable" };
}

export type EngineEventPayload =
  | { type: "status"; status: EngineRunStatus }
  | { type: "text"; text: string }
  | { type: "progress"; message: string }
  | { type: "approval"; requestId: string; tool: string; description: string }
  | { type: "artifact"; artifactId: string; revision: string }
  | { type: "usage"; usage: EngineUsage }
  | { type: "error"; code: string; retryable: boolean };

export interface EngineEvent {
  runId: string;
  eventId: string;
  sequence: number;
  payload: EngineEventPayload;
}

export interface EngineRunContext {
  runId: string;
  binding: EngineBinding;
  idempotencyKey: string;
  signal: AbortSignal;
}

export interface EngineInput {
  text: string;
  attachmentIds: readonly string[];
}

/** Concrete adapters enforce shared policy through injected server-side services.
 * Resolving an engine definition alone does not authorize execution.
 */
export interface EngineAdapter {
  start(context: EngineRunContext, input: EngineInput): AsyncIterable<EngineEvent>;
  continue(context: EngineRunContext, session: NativeSessionReference, input: EngineInput): AsyncIterable<EngineEvent>;
  cancel(context: EngineRunContext, session: NativeSessionReference): Promise<"requested" | "confirmed">;
  reconcile(context: EngineRunContext, session: NativeSessionReference): Promise<EngineRunStatus>;
  resumeFromCursor(context: EngineRunContext, cursor: string | null): AsyncIterable<EngineEvent>;
  respondToApproval(context: EngineRunContext, requestId: string, decision: "allow" | "deny"): Promise<void>;
  erase(context: EngineRunContext, session: NativeSessionReference): Promise<"confirmed" | "unsupported">;
  dispose(): Promise<void>;
}
