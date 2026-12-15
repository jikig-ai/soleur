import type { EngineEvent, EngineInput, EngineRunContext, EngineSelection } from "./agent-engine-contract";
import { dispatchConversationEngineRun } from "./agent-engine-dispatch";
import type { EngineDataEgressEvidence } from "./agent-engine-data-egress-policy";
import type { ReviewedEngineRegistry } from "./agent-engine-adapter-factory";
import { buildAgentSandboxConfig, type AgentSandboxConfig } from "./agent-runner-sandbox-config";
import {
  createOpencodeWebEngineFactoriesForBindingPrepared,
  type OpencodeWebBinding,
  type OpencodeWebRuntimeOptions,
  type OpencodeWebRuntimePreparedOptions,
} from "./opencode-web-runtime";
import { brandOpencodeSandboxConfig, createOpencodeTenantRoots } from "./opencode-launcher";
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
const productionOpencodeEuTenantLoader = async (_workspaceId: string): Promise<boolean> => true;

/**
 * Production founder-cap check (#14188 Phase 2): no per-tenant Model-1 cap
 * store exists (`byok-cap-rpc.ts` is the BYOK audit RPC; `cc-cost-caps.ts`
 * holds runner env caps), so production fails closed `false` until a real
 * cap mechanism lands. Never defaulted to pass.
 */
const productionOpencodeCapCheck = async (_workspaceId: string): Promise<boolean> => false;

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
  // Single derivation (#14223): the cap loader runs ONCE — the memoized
  // promise feeds both the resolver snapshot and the Model-1 lease, so
  // the two gates cannot diverge. EU and cap derive in parallel (#14224).
  const capPromise: Promise<boolean> = (async () => {
    try {
      const value = await checkCap(workspaceId);
      if (typeof value !== "boolean") throw factsInvalid("OpenCode cap check must return an explicit boolean");
      return value;
    } catch (error) {
      if (isOpencodeCodedError(error) && error.code === "opencode_request_facts_invalid") throw error;
      throw opencodeError("OpenCode founder-cap check failed", "opencode_cap_check_failed", { cause: error });
    }
  })();
  const capCallback = (): Promise<boolean> => capPromise;
  const euPromise: Promise<boolean> = (async () => {
    try {
      const value = await loadEuTenant(workspaceId);
      if (typeof value !== "boolean") throw factsInvalid("OpenCode residency loader must return an explicit boolean");
      return value;
    } catch (error) {
      if (isOpencodeCodedError(error) && error.code === "opencode_request_facts_invalid") throw error;
      throw opencodeError("OpenCode residency derivation failed", "opencode_request_facts_invalid", { cause: error });
    }
  })();
  const [euTenant, capWithinLimit] = await Promise.all([euPromise, capPromise]);
  return { euTenant, capWithinLimit, capCallback };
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

/** Sandbox config for an OpenCode run: every derived tenant root deny-read.
 *  The returned config is BRANDED (#14220) — the only sandbox configs
 *  production construction and transport spawn accept. */
export function buildOpencodeSandboxConfig(
  workspacePath: string,
  opts: { tenantBase: string; tenantKey: string; allowGithubEgress?: boolean; allowWebEgress?: boolean },
): AgentSandboxConfig {
  return brandOpencodeSandboxConfig(buildAgentSandboxConfig(workspacePath, {
    allowGithubEgress: opts.allowGithubEgress,
    allowWebEgress: opts.allowWebEgress,
    denyReadExtra: deriveOpencodeDenyReadRoots(opts.tenantBase, opts.tenantKey),
  }));
}

export type OpencodeDispatchRuntimeOptions = Omit<
  OpencodeWebRuntimeOptions, "authMode" | "euTenant" | "capWithinLimit" | "sandboxConfig"
> & { factLoaders?: OpencodeRequestFactLoaders };

/** Fabrication keys a dispatch caller may never supply (#14219): checked
 *  at runtime in prepare because `...rest` would otherwise re-admit them. */
const DISPATCH_SEAM_KEYS = [
  "routeTable", "binaryPath", "transport", "spawnImpl", "createOpencode",
  "byokProvider", "model1Provider", "sandboxConfig", "euTenant", "capWithinLimit", "authMode",
] as const;

function assertNoDispatchSeams(runtime: OpencodeDispatchRuntimeOptions): void {
  const record = runtime as unknown as Record<string, unknown>;
  if (DISPATCH_SEAM_KEYS.some((key) => key in record)) {
    throw opencodeError(
      "OpenCode dispatch runtime forbids fabrication seams (providers/transport/spawn/facts are derived, never caller-supplied)",
      "opencode_test_seam_forbidden",
    );
  }
}

/**
 * Shared wiring step (conversation + routine): derive facts, then construct
 * with production options only. The same derived cap callback feeds the
 * resolver (via `capWithinLimit`) and a dispatch-constructed Model-1 lease.
 */
export async function prepareOpencodeRuntimeForBinding(
  runtime: OpencodeDispatchRuntimeOptions,
  binding: OpencodeWebBinding,
  workspaceId: string,
): Promise<Omit<OpencodeWebRuntimePreparedOptions, "authMode"> & { binding: OpencodeWebBinding }> {
  assertNoDispatchSeams(runtime);
  const { factLoaders, ...rest } = runtime;
  const facts = await deriveOpencodeRequestFacts(workspaceId, factLoaders ?? {});
  // The ONLY Model-1 cap path (#14219/#14223): dispatch constructs the
  // lease from the single derived (memoized) cap snapshot. A caller-
  // supplied model1Provider was rejected above.
  const model1Provider = binding.authMode === "model1"
    ? createOpencodeModel1Provider({
        providerId: rest.providerId,
        loadKey: factLoaders?.loadModel1Key ?? (async () => null),
        capWithinLimit: facts.capCallback,
      })
    : undefined;
  // Deny-read wiring (#14220): built here from the runtime's tenant base
  // with tenantKey BOUND to the persisted workspaceId, branded, and
  // consumed by the transport spawn gate.
  const sandboxConfig = rest.tenantBase && rest.cwd
    ? buildOpencodeSandboxConfig(rest.cwd, { tenantBase: rest.tenantBase(), tenantKey: workspaceId })
    : undefined;
  return {
    ...rest,
    tenantKey: workspaceId,
    workspaceId,
    ...(model1Provider ? { model1Provider } : {}),
    ...(sandboxConfig ? { sandboxConfig } : {}),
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
  registry?: ReviewedEngineRegistry;
}

/**
 * THE persisted-binding parse (#14221) — the single explained cast site
 * shared by both wrappers. Refuses typed when the persisted binding is
 * absent/malformed, is not OpenCode, lacks a workspaceId (no caller
 * substitution, ever), or its workspaceId differs from the run context's
 * binding workspaceId (check scope = action scope).
 */
export function readOpencodePersistedBinding(
  persisted: unknown,
  contextWorkspaceId: string | undefined,
): { authMode: string; workspaceId: string } {
  const mismatch = () => opencodeError(
    "persisted run is not OpenCode-bound to this workspace",
    "opencode_binding_mismatch",
  );
  if (!persisted || typeof persisted !== "object" || !("binding" in persisted)) throw mismatch();
  const binding: unknown = (persisted as { binding: unknown }).binding;
  if (!binding || typeof binding !== "object") throw mismatch();
  const record = binding as { engineId?: unknown; authMode?: unknown; workspaceId?: unknown };
  if (record.engineId !== OPENCODE_ENGINE_ID) throw mismatch();
  if (typeof record.authMode !== "string" || !record.authMode) throw mismatch();
  if (typeof record.workspaceId !== "string" || !record.workspaceId.trim()) throw mismatch();
  if (!contextWorkspaceId || record.workspaceId !== contextWorkspaceId) throw mismatch();
  return { authMode: record.authMode, workspaceId: record.workspaceId };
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
