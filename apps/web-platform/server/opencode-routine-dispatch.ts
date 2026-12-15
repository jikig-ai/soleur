import type { EngineEvent, EngineInput, EngineRunContext, EngineSelection } from "./agent-engine-contract";
import { dispatchRoutineEngineRun } from "./agent-engine-dispatch";
import type { EngineDataEgressEvidence } from "./agent-engine-data-egress-policy";
import type { ReviewedEngineRegistry } from "./agent-engine-adapter-factory";
import { OPENCODE_ENGINE_ID, opencodeError } from "./opencode-route-config";
import {
  createOpencodeWebEngineFactoriesForBinding,
} from "./opencode-web-runtime";
import {
  prepareOpencodeRuntimeForBinding,
  type OpencodeDispatchRuntimeOptions,
} from "./opencode-conversation-dispatch";

interface RoutineBindingRepository {
  getRoutineRun(routineId: string, routineRunId: string): Promise<unknown>;
  getRun(runId: string): Promise<unknown>;
  appendEvent?(event: EngineEvent): Promise<unknown>;
}

export interface OpencodeRoutineDispatchOptions {
  repository: RoutineBindingRepository;
  runtime: OpencodeDispatchRuntimeOptions;
  routineId: string;
  routineRunId: string;
  input: EngineInput;
  context: EngineRunContext;
  /** Required (#14188 Phase 3): no selection-less OpenCode dispatch path. */
  selection: EngineSelection;
  evidence: EngineDataEgressEvidence;
  workspaceId?: string;
  registry?: ReviewedEngineRegistry;
}

/** Dispatch one persisted OpenCode routine run without falling back to another engine. */
export async function* dispatchOpencodeRoutineRun(
  options: OpencodeRoutineDispatchOptions,
): AsyncGenerator<EngineEvent> {
  const persisted = await options.repository.getRoutineRun(options.routineId, options.routineRunId);
  const binding = persisted && typeof persisted === "object" && "binding" in persisted
    ? (persisted as { binding: { engineId?: unknown; authMode?: unknown; workspaceId?: unknown } }).binding
    : null;
  if (!binding || binding.engineId !== OPENCODE_ENGINE_ID || typeof binding.authMode !== "string") {
    throw opencodeError("persisted routine is not OpenCode-bound", "opencode_binding_mismatch");
  }
  const workspaceId = typeof binding.workspaceId === "string" && binding.workspaceId
    ? binding.workspaceId
    : (options.workspaceId ?? options.runtime.workspaceId ?? "");
  const runtime = await prepareOpencodeRuntimeForBinding(
    options.runtime,
    { engineId: OPENCODE_ENGINE_ID, authMode: binding.authMode },
    workspaceId,
  );
  const factories = createOpencodeWebEngineFactoriesForBinding(runtime);
  if (!factories.opencode) {
    throw opencodeError("OpenCode adapter factory is unavailable", "opencode_adapter_unavailable");
  }
  yield* dispatchRoutineEngineRun({
    repository: options.repository,
    factories: { opencode: factories.opencode },
    registry: options.registry,
    routineId: options.routineId,
    routineRunId: options.routineRunId,
    input: options.input,
    context: options.context,
    egress: { selection: options.selection, evidence: options.evidence },
    eventSink: options.repository.appendEvent
      ? { appendEvent: options.repository.appendEvent.bind(options.repository) }
      : undefined,
  });
}
