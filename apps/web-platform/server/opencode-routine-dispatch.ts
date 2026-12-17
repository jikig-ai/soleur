import type { EngineEvent, EngineInput, EngineRunContext, EngineSelection } from "./agent-engine-contract";
import { dispatchRoutineEngineRun } from "./agent-engine-dispatch";
import type { ReviewedEngineRegistry } from "./agent-engine-adapter-factory";
import { OPENCODE_ENGINE_ID, opencodeError, type OpencodeAuthMode } from "./opencode-route-config";
import {
  createOpencodeWebEngineFactoriesForBindingPrepared,
} from "./opencode-web-runtime";
import {
  prepareOpencodeRuntimeForBinding,
  readOpencodePersistedBinding,
  resolveReviewedOpencodeEgressEvidence,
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
  registry?: ReviewedEngineRegistry;
}

/** Dispatch one persisted OpenCode routine run without falling back to another engine. */
export async function* dispatchOpencodeRoutineRun(
  options: OpencodeRoutineDispatchOptions,
): AsyncGenerator<EngineEvent> {
  const persisted = await options.repository.getRoutineRun(options.routineId, options.routineRunId);
  const binding = readOpencodePersistedBinding(persisted, options.context.binding?.workspaceId);
  const runtime = await prepareOpencodeRuntimeForBinding(
    options.runtime,
    { engineId: OPENCODE_ENGINE_ID, authMode: binding.authMode },
    binding.workspaceId,
  );
  const factories = createOpencodeWebEngineFactoriesForBindingPrepared(runtime);
  if (!factories.opencode) {
    throw opencodeError("OpenCode adapter factory is unavailable", "opencode_adapter_unavailable");
  }
  const dataClass = runtime.dataClass ?? "synthetic";
  const authMode = binding.authMode as OpencodeAuthMode;
  const selection: EngineSelection = {
    engineId: OPENCODE_ENGINE_ID,
    authMode,
    operation: "existing-run",
    workflow: "routine",
    dataClass,
    requiredCapabilities: [],
    now: Date.now(),
  };
  const evidence = resolveReviewedOpencodeEgressEvidence({
    providerId: options.runtime.providerId,
    modelId: options.runtime.modelId,
    authMode,
    dataClass,
  });
  yield* dispatchRoutineEngineRun({
    repository: options.repository,
    factories: { opencode: factories.opencode },
    registry: options.registry,
    routineId: options.routineId,
    routineRunId: options.routineRunId,
    input: options.input,
    context: options.context,
    egress: { selection, evidence },
    eventSink: options.repository.appendEvent
      ? { appendEvent: options.repository.appendEvent.bind(options.repository) }
      : undefined,
  });
}
