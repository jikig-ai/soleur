import type {
  EngineAdapter,
  EngineEvent,
  EngineInput,
  EngineRunContext,
} from "./agent-engine-contract";
import { createReviewedEngineAdapter, type EngineAdapterFactory, type ReviewedEngineRegistry } from "./agent-engine-adapter-factory";
import {
  authorizeEngineDataEgress,
  type EngineDataEgressEvidence,
} from "./agent-engine-data-egress-policy";
import type { EngineSelection } from "./agent-engine-contract";
import { createEngineObservability, type EngineObservability } from "./agent-engine-observability";
import { CODEX_ENGINE_ID } from "./codex-code-adapter";
import { OPENCODE_ENGINE_ID, opencodeError } from "./opencode-route-config";

interface BindingRepository {
  getRun(runId: string): Promise<unknown>;
}
interface ConversationBindingRepository extends BindingRepository {
  getConversationRun(conversationId: string): Promise<unknown>;
}
interface RoutineBindingRepository extends BindingRepository {
  getRoutineRun(routineId: string, routineRunId: string): Promise<unknown>;
}
interface EventSink {
  appendEvent(event: EngineEvent): Promise<unknown>;
}

type NewRunRepository = BindingRepository & {
  bind(input: Record<string, unknown>): Promise<unknown>;
};

const ENGINE_RUN_STATUSES = new Set([
  "queued", "running", "waiting", "cancel_requested",
  "completed", "failed", "cancelled",
]);

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function isEngineUsage(value: unknown): boolean {
  if (!isRecord(value) || !Array.isArray(value.native) || !isRecord(value.cost)) return false;
  if (!value.native.every((unit) =>
    isRecord(unit) && typeof unit.unit === "string" && Number.isFinite(unit.value),
  )) return false;
  if (value.cost.provenance === "unavailable") return true;
  return (value.cost.provenance === "reported" || value.cost.provenance === "estimated")
    && typeof value.cost.amount === "number"
    && Number.isFinite(value.cost.amount)
    && typeof value.cost.currency === "string";
}

function isEngineEventPayload(value: unknown): value is EngineEvent["payload"] {
  if (!isRecord(value) || typeof value.type !== "string") return false;
  switch (value.type) {
    case "status": return typeof value.status === "string" && ENGINE_RUN_STATUSES.has(value.status);
    case "text": return typeof value.text === "string";
    case "progress": return typeof value.message === "string";
    case "approval": return typeof value.requestId === "string"
      && typeof value.tool === "string" && typeof value.description === "string";
    case "artifact": return typeof value.artifactId === "string" && typeof value.revision === "string";
    case "usage": return isEngineUsage(value.usage);
    case "error": return typeof value.code === "string" && typeof value.retryable === "boolean";
    default: return false;
  }
}

function validateDispatchedEvent(
  event: EngineEvent,
  runId: string,
  lastSequence: number,
  seenEventIds: Set<string>,
): void {
  if (
    !event ||
    event.runId !== runId ||
    typeof event.eventId !== "string" ||
    event.eventId.length === 0 ||
    !Number.isInteger(event.sequence) ||
    event.sequence < 1
  ) {
    throw new Error("engine event does not match bound run");
  }
  if (!isEngineEventPayload(event.payload)) {
    throw new Error("engine event payload is invalid");
  }
  if (event.sequence <= lastSequence) {
    throw new Error("engine event sequence is stale or duplicated");
  }
  if (seenEventIds.has(event.eventId)) {
    throw new Error("engine event ID is duplicated");
  }
  seenEventIds.add(event.eventId);
}

function assertPersistedRunId(persisted: object, runId: string): void {
  const persistedId = (persisted as { id?: unknown }).id;
  if (persistedId !== undefined && persistedId !== runId) {
    throw new Error("persisted engine binding does not match run");
  }
}

/** Typed coded egress refusal (#14224): message kept for existing
 *  consumers; `code` matches the new modules' coded-error style. */
export interface EngineEgressEvidenceError extends Error {
  readonly code: "engine_egress_evidence_required";
}
export function engineEgressEvidenceError(): EngineEgressEvidenceError {
  return Object.assign(new Error("engine_egress_evidence_required"), {
    code: "engine_egress_evidence_required" as const,
  });
}

function assertRemoteEngineEgress(engineId: string, egress: unknown): void {
  // #14188 Phase 3/#14224: OpenCode joins Codex — selection+evidence
  // required, so every OpenCode dispatch passes `registry.resolve`
  // qualification. Engine ids are the single-sourced constants, never
  // literals. The selection-less fallback stays for other engines.
  if ((engineId === CODEX_ENGINE_ID || engineId === OPENCODE_ENGINE_ID) && !egress) {
    throw engineEgressEvidenceError();
  }
}

/** #14225 PATH-16: OpenCode persisted bindings execute only through the
 *  reviewed registry channel. Caller-adapter dispatch and bound lifecycle
 *  entry points pass false and refuse typed before adapter invocation. */
function assertReviewedChannelForOpenCode(bindingEngineId: unknown, viaReviewedRegistry: boolean): void {
  if (bindingEngineId === OPENCODE_ENGINE_ID && !viaReviewedRegistry) {
    throw opencodeError(
      "OpenCode dispatch requires the reviewed registry channel",
      "opencode_dispatch_requires_registry",
    );
  }
}

async function* persistAndYieldEvents(
  events: AsyncIterable<EngineEvent>,
  runId: string,
  eventSink: EventSink | undefined,
): AsyncGenerator<EngineEvent> {
  let lastSequence = 0;
  const seenEventIds = new Set<string>();
  for await (const event of events) {
    validateDispatchedEvent(event, runId, lastSequence, seenEventIds);
    lastSequence = event.sequence;
    if (eventSink) await eventSink.appendEvent(event);
    yield event;
  }
}

interface DispatchOptions {
  repository: BindingRepository;
  persistedRun?: unknown;
  adapter: Pick<EngineAdapter, "start">;
  adapterEngineId?: string;
  eventSink?: EventSink;
  observability?: EngineObservability;
  runId: string;
  input: EngineInput;
  context: EngineRunContext;
}

export async function* dispatchBoundEngineRunFromRegistry(options: {
  repository: BindingRepository;
  persistedRun?: unknown;
  factories: Readonly<Record<string, EngineAdapterFactory>>;
  registry?: ReviewedEngineRegistry;
  eventSink?: EventSink;
  observability?: EngineObservability;
  egress?: { selection: EngineSelection; evidence?: EngineDataEgressEvidence };
  runId: string;
  input: EngineInput;
  context: EngineRunContext;
}): AsyncGenerator<EngineEvent> {
  const persisted = options.persistedRun ?? await options.repository.getRun(options.runId);
  if (!persisted || typeof persisted !== "object") throw new Error("persisted engine binding not found");
  assertPersistedRunId(persisted, options.runId);
  const binding = (persisted as { binding?: EngineRunContext["binding"] }).binding ??
    (persisted as unknown as EngineRunContext["binding"]);
  assertRemoteEngineEgress(binding.engineId, options.egress);
  if (options.egress) {
    const persistedAuthMode = (binding as { authMode?: unknown }).authMode;
    if (
      options.egress.selection.engineId !== binding.engineId
      || (persistedAuthMode !== undefined && options.egress.selection.authMode !== persistedAuthMode)
    ) {
      throw new Error("egress selection does not match persisted engine binding");
    }
    authorizeEngineDataEgress(options.egress.selection, options.egress.evidence);
  }
  const adapter = createReviewedEngineAdapter(
    binding.engineId,
    options.factories,
    "existing-run",
    options.registry,
    options.egress?.selection,
  );
  try {
    yield* dispatchBoundEngineRunInternal({
      repository: options.repository,
      persistedRun: persisted,
      adapter,
      adapterEngineId: binding.engineId,
      eventSink: options.eventSink,
      observability: options.observability,
      runId: options.runId,
      input: options.input,
      context: options.context,
    }, true);
  } finally {
    await adapter.dispose();
  }
}

/** Resolve a conversation's immutable binding before selecting any provider adapter. */
export async function* dispatchConversationEngineRun(options: {
  repository: ConversationBindingRepository;
  persistedRun?: unknown;
  factories: Readonly<Record<string, EngineAdapterFactory>>;
  registry?: ReviewedEngineRegistry;
  eventSink?: EventSink;
  observability?: EngineObservability;
  egress?: { selection: EngineSelection; evidence?: EngineDataEgressEvidence };
  conversationId: string;
  input: EngineInput;
  context: EngineRunContext;
}): AsyncGenerator<EngineEvent> {
  const persisted = options.persistedRun ?? await options.repository.getConversationRun(options.conversationId);
  if (!persisted || typeof persisted !== "object") {
    throw new Error("persisted conversation engine binding not found");
  }
  const binding = (persisted as { binding?: EngineRunContext["binding"] }).binding ??
    (persisted as unknown as EngineRunContext["binding"]);
  if (binding.execution?.kind !== "conversation" || binding.execution.conversationId !== options.conversationId) {
    throw new Error("persisted conversation engine binding does not match conversation");
  }
  const runId = (persisted as { id?: unknown }).id;
  if (typeof runId !== "string" || runId.length === 0) {
    throw new Error("persisted conversation engine binding has no run id");
  }
  yield* dispatchBoundEngineRunFromRegistry({
    repository: options.repository,
    persistedRun: persisted,
    factories: options.factories,
    registry: options.registry,
    eventSink: options.eventSink,
    observability: options.observability,
    egress: options.egress,
    runId,
    input: options.input,
    context: options.context,
  });
}

/** Resolve a routine's immutable binding before selecting any provider adapter. */
export async function* dispatchRoutineEngineRun(options: {
  repository: RoutineBindingRepository;
  factories: Readonly<Record<string, EngineAdapterFactory>>;
  registry?: ReviewedEngineRegistry;
  eventSink?: EventSink;
  observability?: EngineObservability;
  egress?: { selection: EngineSelection; evidence?: EngineDataEgressEvidence };
  routineId: string;
  routineRunId: string;
  input: EngineInput;
  context: EngineRunContext;
}): AsyncGenerator<EngineEvent> {
  const persisted = await options.repository.getRoutineRun(options.routineId, options.routineRunId);
  if (!persisted || typeof persisted !== "object") {
    throw new Error("persisted routine engine binding not found");
  }
  const binding = (persisted as { binding?: EngineRunContext["binding"] }).binding ??
    (persisted as unknown as EngineRunContext["binding"]);
  if (
    binding.execution?.kind !== "routine" ||
    binding.execution.routineId !== options.routineId ||
    binding.execution.routineRunId !== options.routineRunId
  ) {
    throw new Error("persisted routine engine binding does not match routine");
  }
  const runId = (persisted as { id?: unknown }).id;
  if (typeof runId !== "string" || runId.length === 0) {
    throw new Error("persisted routine engine binding has no run id");
  }
  yield* dispatchBoundEngineRunFromRegistry({
    repository: options.repository,
    factories: options.factories,
    registry: options.registry,
    eventSink: options.eventSink,
    observability: options.observability,
    egress: options.egress,
    runId,
    input: options.input,
    context: options.context,
  });
}

/** Dispatch is binding-first: no persisted run means no provider invocation. */
async function* dispatchBoundEngineRunInternal(
  options: DispatchOptions,
  viaReviewedRegistry: boolean,
): AsyncGenerator<EngineEvent> {
  const persisted = options.persistedRun ?? await options.repository.getRun(options.runId);
  if (!persisted || typeof persisted !== "object") {
    throw new Error("persisted engine binding not found");
  }
  assertPersistedRunId(persisted, options.runId);

  const context = {
    ...options.context,
    runId: options.runId,
    binding: (persisted as { binding?: EngineRunContext["binding"] }).binding ??
      (persisted as unknown as EngineRunContext["binding"]),
  } as EngineRunContext;
  if (options.adapterEngineId && context.binding.engineId !== options.adapterEngineId) {
    throw new Error("persisted engine binding does not match adapter");
  }
  assertReviewedChannelForOpenCode(context.binding.engineId, viaReviewedRegistry);
  const observability = options.observability ?? createEngineObservability();
  const metadata = {
    engineId: context.binding.engineId,
    workspaceId: context.binding.workspaceId,
    runId: context.runId,
    adapterVersion: context.binding.adapterVersion,
    ...(context.binding.execution?.kind === "conversation"
      ? { conversationId: context.binding.execution.conversationId }
      : context.binding.execution?.kind === "routine"
        ? { routineId: context.binding.execution.routineId, routineRunId: context.binding.execution.routineRunId }
        : {}),
  };
  observability.emit("engine_dispatch_started", metadata);
  try {
    let lastSequence = 0;
    const seenEventIds = new Set<string>();
    for await (const event of options.adapter.start(context, options.input)) {
      validateDispatchedEvent(event, options.runId, lastSequence, seenEventIds);
      lastSequence = event.sequence;
      observability.emit("engine_dispatch_progress", { ...metadata, sequence: event.sequence, status: event.payload.type });
      if (options.eventSink) await options.eventSink.appendEvent(event);
      yield event;
    }
    observability.emit("engine_dispatch_completed", metadata);
  } catch (error) {
    observability.emit("engine_dispatch_failed", {
      ...metadata,
      failureClass: error instanceof Error && "code" in error && typeof error.code === "string" ? error.code : "provider_error",
    });
    throw error;
  }
}

/** Caller-adapter dispatch entry (#14225 PATH-16): OpenCode persisted
 *  bindings refuse unless reached through the reviewed registry channel. */
export async function* dispatchBoundEngineRun(
  options: DispatchOptions,
): AsyncGenerator<EngineEvent> {
  yield* dispatchBoundEngineRunInternal(options, false);
}

type LifecycleRepository = BindingRepository;

async function loadBoundContext(options: {
  repository: LifecycleRepository;
  runId: string;
  context: EngineRunContext;
  adapterEngineId?: string;
}): Promise<EngineRunContext> {
  const persisted = await options.repository.getRun(options.runId);
  if (!persisted || typeof persisted !== "object") throw new Error("persisted engine binding not found");
  assertPersistedRunId(persisted, options.runId);
  const context = {
    ...options.context,
    runId: options.runId,
    binding: (persisted as { binding?: EngineRunContext["binding"] }).binding ??
      (persisted as unknown as EngineRunContext["binding"]),
  } as EngineRunContext;
  if (options.adapterEngineId && context.binding.engineId !== options.adapterEngineId) {
    throw new Error("persisted engine binding does not match adapter");
  }
  assertReviewedChannelForOpenCode(context.binding.engineId, false);
  return context;
}

export async function cancelBoundEngineRun(options: {
  repository: LifecycleRepository;
  adapter: Pick<EngineAdapter, "cancel">;
  adapterEngineId?: string;
  runId: string;
  context: EngineRunContext;
  session: Parameters<EngineAdapter["cancel"]>[1];
}): Promise<ReturnType<EngineAdapter["cancel"]>> {
  const context = await loadBoundContext(options);
  return options.adapter.cancel(context, options.session);
}

export async function reconcileBoundEngineRun(options: {
  repository: LifecycleRepository;
  adapter: Pick<EngineAdapter, "reconcile">;
  adapterEngineId?: string;
  observability?: EngineObservability;
  runId: string;
  context: EngineRunContext;
  session: Parameters<EngineAdapter["reconcile"]>[1];
}): Promise<ReturnType<EngineAdapter["reconcile"]>> {
  const context = await loadBoundContext(options);
  const status = await options.adapter.reconcile(context, options.session);
  (options.observability ?? createEngineObservability()).emit("engine_session_reconciled", {
    engineId: context.binding.engineId,
    workspaceId: context.binding.workspaceId,
    runId: context.runId,
    status,
  });
  return status;
}

export async function* continueBoundEngineRun(options: {
  repository: LifecycleRepository;
  adapter: Pick<EngineAdapter, "continue">;
  eventSink?: EventSink;
  adapterEngineId?: string;
  runId: string;
  context: EngineRunContext;
  session: Parameters<EngineAdapter["continue"]>[1];
  input: EngineInput;
}): AsyncGenerator<EngineEvent> {
  const context = await loadBoundContext(options);
  yield* persistAndYieldEvents(
    options.adapter.continue(context, options.session, options.input),
    options.runId,
    options.eventSink,
  );
}

export async function* resumeBoundEngineRun(options: {
  repository: LifecycleRepository;
  adapter: Pick<EngineAdapter, "resumeFromCursor">;
  eventSink?: EventSink;
  adapterEngineId?: string;
  runId: string;
  context: EngineRunContext;
  cursor: string | null;
}): AsyncGenerator<EngineEvent> {
  const context = await loadBoundContext(options);
  yield* persistAndYieldEvents(
    options.adapter.resumeFromCursor(context, options.cursor),
    options.runId,
    options.eventSink,
  );
}

export async function respondToApprovalBoundEngineRun(options: {
  repository: LifecycleRepository;
  adapter: Pick<EngineAdapter, "respondToApproval">;
  adapterEngineId?: string;
  runId: string;
  context: EngineRunContext;
  requestId: string;
  decision: "allow" | "deny";
}): Promise<void> {
  const context = await loadBoundContext(options);
  await options.adapter.respondToApproval(context, options.requestId, options.decision);
}

export async function eraseBoundEngineRun(options: {
  repository: LifecycleRepository;
  adapter: Pick<EngineAdapter, "erase">;
  adapterEngineId?: string;
  runId: string;
  context: EngineRunContext;
  session: Parameters<EngineAdapter["erase"]>[1];
}): Promise<ReturnType<EngineAdapter["erase"]>> {
  const context = await loadBoundContext(options);
  return options.adapter.erase(context, options.session);
}

export async function* dispatchNewEngineRun(options: {
  repository: NewRunRepository;
  adapter: Pick<EngineAdapter, "start">;
  adapterEngineId?: string;
  eventSink?: EventSink;
  binding: Record<string, unknown>;
  input: EngineInput;
  context: EngineRunContext;
}): AsyncGenerator<EngineEvent> {
  assertReviewedChannelForOpenCode((options.binding as { engineId?: unknown }).engineId, false);
  const created = await options.repository.bind(options.binding);
  if (!created || typeof created !== "object" || !("id" in created)) {
    throw new Error("engine run binding did not return a run id");
  }
  yield* dispatchBoundEngineRun({
    repository: options.repository,
    adapter: options.adapter,
    adapterEngineId: options.adapterEngineId,
    eventSink: options.eventSink,
    runId: String((created as { id: unknown }).id),
    input: options.input,
    context: options.context,
  });
}
