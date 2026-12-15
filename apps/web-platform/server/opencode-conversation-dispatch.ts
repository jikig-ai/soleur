import type { EngineEvent, EngineInput, EngineRunContext, EngineSelection } from "./agent-engine-contract";
import { dispatchConversationEngineRun } from "./agent-engine-dispatch";
import type { EngineDataEgressEvidence } from "./agent-engine-data-egress-policy";
import type { ReviewedEngineRegistry } from "./agent-engine-adapter-factory";
import { buildAgentSandboxConfig, type AgentSandboxConfig } from "./agent-runner-sandbox-config";
import {
  createOpencodeWebEngineFactoriesForBinding,
  type OpencodeWebBinding,
  type OpencodeWebRuntimeOptions,
} from "./opencode-web-runtime";
import { createOpencodeTenantRoots } from "./opencode-launcher";
import { createOpencodeModel1Provider } from "./opencode-credential-provider";
import {
  OPENCODE_ENGINE_ID,
  isOpencodeCodedError,
  opencodeError,
} from "./opencode-route-config";

/**
 * Production EU-residency loader (#14188 Phase 2): no EU/region column exists
 * on `workspaces`/`organizations` today (verified migration 053), so the
 * production loader fails closed `true` — unknown ⇒ treat as EU tenant and
 * EU-ineligible routes deny at the resolver. Swap internals only when a real
 * residency source lands.
 */
export const productionOpencodeEuTenantLoader = async (_workspaceId: string): Promise<boolean> => true;

/**
 * Production founder-cap check (#14188 Phase 2): no per-tenant Model-1 cap
 * store exists (`byok-cap-rpc.ts` is the BYOK audit RPC; `cc-cost-caps.ts`
 * holds runner env caps), so production fails closed `false` until a real
 * cap mechanism lands. Never defaulted to pass.
 */
export const productionOpencodeCapCheck = async (_workspaceId: string): Promise<boolean> => false;

export interface OpencodeRequestFactLoaders {
  loadEuTenant?: (workspaceId: string) => Promise<boolean>;
  checkCapWithinLimit?: (workspaceId: string) => Promise<boolean>;
  loadModel1Key?: () => Promise<string | null>;
}

export interface OpencodeDerivedRequestFacts {
  euTenant: boolean;
  capWithinLimit: boolean;
  /** The one derived cap callback: feeds both the resolver and the Model-1 lease. */
  capCallback: () => Promise<boolean>;
}

function factsInvalid(message: string): Error {
  return opencodeError(message, "opencode_request_facts_invalid");
}

/**
 * Derive request facts in the wiring caller (#14188 Phase 2): explicit
 * booleans, never defaulted-by-omission. Non-boolean loader output or a
 * loader throw refuses typed before any factory construction.
 */
export async function deriveOpencodeRequestFacts(
  workspaceId: string,
  loaders: OpencodeRequestFactLoaders = {},
): Promise<OpencodeDerivedRequestFacts> {
  if (!workspaceId?.trim()) throw factsInvalid("OpenCode request facts require a workspace id");
  const loadEuTenant = loaders.loadEuTenant ?? productionOpencodeEuTenantLoader;
  const checkCap = loaders.checkCapWithinLimit ?? productionOpencodeCapCheck;
  let euTenant: boolean;
  try {
    const value = await loadEuTenant(workspaceId);
    if (typeof value !== "boolean") throw factsInvalid("OpenCode residency loader must return an explicit boolean");
    euTenant = value;
  } catch (error) {
    if (isOpencodeCodedError(error) && error.code === "opencode_request_facts_invalid") throw error;
    throw factsInvalid("OpenCode residency derivation failed");
  }
  const capCallback = async (): Promise<boolean> => {
    try {
      const value = await checkCap(workspaceId);
      if (typeof value !== "boolean") throw factsInvalid("OpenCode cap check must return an explicit boolean");
      return value;
    } catch (error) {
      if (isOpencodeCodedError(error) && error.code === "opencode_request_facts_invalid") throw error;
      throw opencodeError("OpenCode founder-cap check failed", "opencode_cap_check_failed");
    }
  };
  return { euTenant, capWithinLimit: await capCallback(), capCallback };
}

/**
 * Deny-read roots at the base-owning seam (#14188 Phase 5): derived from
 * `createOpencodeTenantRoots(tenantBase(), tenantKey)` here, where the real
 * tenant base is known — never at the generic query-options seam.
 */
export function deriveOpencodeDenyReadRoots(tenantBase: string, tenantKey: string): string[] {
  const roots = createOpencodeTenantRoots(tenantBase, tenantKey);
  return [
    roots.tenantRoot, roots.home, roots.configHome, roots.dataHome,
    roots.cacheHome, roots.stateHome, roots.configDir, roots.dataDir,
  ];
}

/** Sandbox config for an OpenCode run: every derived tenant root deny-read. */
export function buildOpencodeSandboxConfig(
  workspacePath: string,
  opts: { tenantBase: string; tenantKey: string; allowGithubEgress?: boolean; allowWebEgress?: boolean },
): AgentSandboxConfig {
  return buildAgentSandboxConfig(workspacePath, {
    allowGithubEgress: opts.allowGithubEgress,
    allowWebEgress: opts.allowWebEgress,
    denyReadExtra: deriveOpencodeDenyReadRoots(opts.tenantBase, opts.tenantKey),
  });
}

export type OpencodeDispatchRuntimeOptions = Omit<
  OpencodeWebRuntimeOptions, "authMode" | "euTenant" | "capWithinLimit"
> & { factLoaders?: OpencodeRequestFactLoaders };

/**
 * Shared wiring step (conversation + routine): derive facts, then construct
 * with production options only. The same derived cap callback feeds the
 * resolver (via `capWithinLimit`) and a dispatch-constructed Model-1 lease.
 */
export async function prepareOpencodeRuntimeForBinding(
  runtime: OpencodeDispatchRuntimeOptions,
  binding: OpencodeWebBinding,
  workspaceId: string,
): Promise<Omit<OpencodeWebRuntimeOptions, "authMode"> & { binding: OpencodeWebBinding }> {
  const { factLoaders, ...rest } = runtime;
  const facts = await deriveOpencodeRequestFacts(workspaceId, factLoaders ?? {});
  const model1Provider = binding.authMode === "model1" && !rest.model1Provider
    ? createOpencodeModel1Provider({
        providerId: rest.providerId,
        loadKey: factLoaders?.loadModel1Key ?? (async () => null),
        capWithinLimit: facts.capCallback,
      })
    : rest.model1Provider;
  return {
    ...rest,
    ...(model1Provider ? { model1Provider } : {}),
    euTenant: facts.euTenant,
    capWithinLimit: facts.capWithinLimit,
    binding,
  };
}

interface ConversationBindingRepository {
  getConversationRun(conversationId: string): Promise<unknown>;
  getRun(runId: string): Promise<unknown>;
  appendEvent?(event: EngineEvent): Promise<unknown>;
}

export interface OpencodeConversationDispatchOptions {
  repository: ConversationBindingRepository;
  runtime: OpencodeDispatchRuntimeOptions;
  conversationId: string;
  input: EngineInput;
  context: EngineRunContext;
  /** Required (#14188 Phase 3): no selection-less OpenCode dispatch path. */
  selection: EngineSelection;
  evidence: EngineDataEgressEvidence;
  workspaceId?: string;
  registry?: ReviewedEngineRegistry;
}

function readBinding(persisted: unknown): { engineId?: unknown; authMode?: unknown; workspaceId?: unknown } | null {
  if (!persisted || typeof persisted !== "object" || !("binding" in persisted)) return null;
  const binding = (persisted as { binding: unknown }).binding;
  return binding && typeof binding === "object" ? binding as { engineId?: unknown; authMode?: unknown; workspaceId?: unknown } : null;
}

/**
 * Dispatch one persisted OpenCode conversation run. Mirrors
 * `codex-conversation-dispatch.ts`; OpenCode has no WS-event translator, so
 * this wrapper yields `EngineEvent`s like the routine path (#14188 Phase 4.5).
 */
export async function* dispatchOpencodeConversationRun(
  options: OpencodeConversationDispatchOptions,
): AsyncGenerator<EngineEvent> {
  const persisted = await options.repository.getConversationRun(options.conversationId);
  const binding = readBinding(persisted);
  if (!binding || binding.engineId !== OPENCODE_ENGINE_ID || typeof binding.authMode !== "string") {
    throw opencodeError("persisted conversation is not OpenCode-bound", "opencode_binding_mismatch");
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
  yield* dispatchConversationEngineRun({
    repository: options.repository,
    factories: { opencode: factories.opencode },
    conversationId: options.conversationId,
    input: options.input,
    context: options.context,
    registry: options.registry,
    egress: { selection: options.selection, evidence: options.evidence },
    eventSink: options.repository.appendEvent
      ? { appendEvent: options.repository.appendEvent.bind(options.repository) }
      : undefined,
  });
}
