import { DEFAULT_AGENT_ENGINE_ID } from "./agent-engine-contract";

/**
 * Legacy handlers may run only the default engine. A persisted binding for a
 * different reviewed engine must be routed through the engine dispatcher;
 * silently executing Claude here would violate engine stickiness.
 */
export function assertLegacyEngineBinding(persisted: unknown): void {
  if (!persisted || typeof persisted !== "object") {
    throw Object.assign(new Error("persisted engine binding is invalid"), {
      code: "engine_binding_invalid",
    });
  }
  const row = persisted as Record<string, unknown>;
  // normalizeRun() wraps the engine in binding. Raw RPC rows instead carry
  // engine_id and migration 210's nullable, versioned provenance column.
  // Never allow an inner identity to override a conflicting outer one.
  if ("engine_id" in row || "engineId" in row) {
    assertClaudeEngine(row);
    if (!("binding" in row)) return;
    if (typeof row.id === "string" && row.id.length > 0 && "engine_id" in row) {
      const envelope = row.binding;
      if (envelope === null || (typeof envelope === "object"
        && "bindingSchemaVersion" in envelope && envelope.bindingSchemaVersion === "opencode.binding.v1"
        && !("engineId" in envelope) && !("engine_id" in envelope))) return;
    }
  }
  if (!row.binding || typeof row.binding !== "object") {
    throw Object.assign(new Error("persisted engine binding is invalid"), {
      code: "engine_binding_invalid",
    });
  }
  assertClaudeEngine(row.binding as Record<string, unknown>);
}

function assertClaudeEngine(record: Record<string, unknown>): void {
  if (!("engineId" in record || "engine_id" in record)
    || ("engineId" in record && record.engineId !== DEFAULT_AGENT_ENGINE_ID)
    || ("engine_id" in record && record.engine_id !== DEFAULT_AGENT_ENGINE_ID)) {
    throw Object.assign(new Error("persisted engine requires reviewed dispatcher"), {
      code: "engine_dispatch_required",
    });
  }
}

/** Recheck an existing conversation's immutable binding before legacy chat. */
export async function assertLegacyConversationEngineBinding(
  repository: {
    getConversationRun(conversationId: string): Promise<unknown>;
    getConversationBindingState(conversationId: string): Promise<string | null>;
  },
  conversationId: string,
): Promise<void> {
  const persisted = await repository.getConversationRun(conversationId);
  // Conversations created before engine bindings were introduced have no run.
  if (persisted === null) {
    const state = await repository.getConversationBindingState(conversationId);
    if (state === "legacy") return;
    throw Object.assign(new Error("conversation engine binding is missing"), {
      code: "engine_binding_invalid",
    });
  }
  assertLegacyEngineBinding(persisted);
}
