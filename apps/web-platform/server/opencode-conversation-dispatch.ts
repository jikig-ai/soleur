import type { EngineEvent, EngineInput, EngineRunContext, EngineSelection } from "./agent-engine-contract";
import { dispatchConversationEngineRun } from "./agent-engine-dispatch";
import type { EngineDataEgressEvidence } from "./agent-engine-data-egress-policy";
import type { ReviewedEngineRegistry } from "./agent-engine-adapter-factory";
import {
  createOpencodeWebEngineFactoriesForBindingPrepared,
  type OpencodeWebBinding,
  type OpencodeWebRuntimeOptions,
  type OpencodeWebRuntimePreparedOptions,
} from "./opencode-web-runtime";
import { createOpencodeTenantRoots } from "./opencode-launcher";
import { buildDispatchBrandedModel1Provider } from "./opencode-credential-provider";
import { buildOpencodeSandboxConfig, denyReadRootsForTenantRoots } from "./opencode-sandbox";
import {
  OPENCODE_ENGINE_ID,
  OPENCODE_PRODUCTION_ROUTES,
  assertOpencodeTestEnvironment,
  isOpencodeCodedError,
  matchesOpencodeRouteIdentity,
  opencodeError,
  type OpencodeAuthMode,
  type OpencodeRoute,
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
  return denyReadRootsForTenantRoots(createOpencodeTenantRoots(tenantBase, tenantKey));
}

// Sandbox config builder (#14220/#14228): the brand mint is module-private
// in opencode-sandbox.ts; this re-export is the dispatch-seam mint path
// (existing importers keep working, the mint itself is not exported).
export { buildOpencodeSandboxConfig };

export type OpencodeDispatchRuntimeOptions = Omit<
  OpencodeWebRuntimeOptions, "authMode" | "euTenant" | "capWithinLimit" | "sandboxConfig"
> & { factLoaders?: OpencodeRequestFactLoaders };

/** Fabrication keys a dispatch caller may never supply (#14219): checked
 *  at runtime in prepare because `...rest` would otherwise re-admit them. */
const DISPATCH_SEAM_KEYS = [
  "routeTable", "binaryPath", "transport", "spawnImpl", "createOpencode",
  "byokProvider", "model1Provider", "sandboxConfig", "euTenant", "capWithinLimit", "authMode",
  "tenantRoots", "rootsFor",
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
    ? buildDispatchBrandedModel1Provider({
        providerId: rest.providerId,
        loadKey: factLoaders?.loadModel1Key ?? (async () => null),
        derivedCapCallback: facts.capCallback,
      })
    : undefined;
  // Deny-read wiring (#14220/#14228 SEC-F1): tenantKey BOUND to the
  // persisted workspaceId; the branded sandbox builder derives roots
  // from (tenantBase, tenantKey) itself — no caller-supplied roots seam
  // is threaded to the transport, which re-derives from the same pair.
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

export interface ReviewedOpencodeEgressEvidenceInput {
  providerId: string;
  modelId: string;
  authMode: OpencodeAuthMode;
  dataClass: "synthetic" | "customer";
}

export interface ReviewedOpencodeEgressRecord {
  routeId: string;
  dataClass: "synthetic" | "customer";
  endpoint: string;
  vendorDpaStatus: "verified" | "unverified";
  transferGeography: "eea" | "adequacy" | "scc" | "unknown";
  deletionSupport: "verified" | "unsupported" | "unknown";
  approvalRequired: boolean;
  approvalGranted?: boolean;
}

/** No production reviewed-evidence record exists while every route is
 *  non-CONFIRMED/config-off; the enablement PR authors records here. */
const REVIEWED_OPENCODE_EGRESS_RECORDS: readonly ReviewedOpencodeEgressRecord[] = Object.freeze([]);

function resolveReviewedOpencodeEgressEvidenceFrom(
  input: ReviewedOpencodeEgressEvidenceInput,
  records: readonly ReviewedOpencodeEgressRecord[],
  routes: readonly OpencodeRoute[] = OPENCODE_PRODUCTION_ROUTES,
): EngineDataEgressEvidence {
  const unavailable = () => opencodeError(
    "OpenCode reviewed egress evidence is unavailable",
    "opencode_egress_evidence_unavailable",
  );
  const route = routes.find((r) =>
    matchesOpencodeRouteIdentity(r, {
      providerId: input.providerId,
      modelId: input.modelId,
      billingModel: input.authMode,
    }),
  );
  if (!route) throw unavailable();
  const record = records.find((r) => r.routeId === route.routeId && r.dataClass === input.dataClass);
  if (!record) throw unavailable();
  const hostSet = new Set(route.egressHosts.map((host) => host.toLowerCase()));
  if (route.proxyBaseUrl) {
    try {
      hostSet.add(new URL(route.proxyBaseUrl).hostname.toLowerCase());
    } catch {
      throw unavailable();
    }
  }
  let endpointHost: string;
  try {
    endpointHost = new URL(record.endpoint).hostname.toLowerCase();
  } catch {
    throw unavailable();
  }
  if (!hostSet.has(endpointHost)) throw unavailable();
  const allowedHosts = [...hostSet];
  if (
    record.vendorDpaStatus !== "verified" ||
    record.transferGeography === "unknown" ||
    record.deletionSupport === "unknown"
  ) {
    throw unavailable();
  }
  return {
    endpoint: record.endpoint,
    allowedHosts,
    acceptedDataClasses: [input.dataClass],
    vendorDpaStatus: record.vendorDpaStatus,
    transferGeography: record.transferGeography,
    deletionSupport: record.deletionSupport,
    approvalRequired: record.approvalRequired,
    ...(record.approvalGranted !== undefined ? { approvalGranted: record.approvalGranted } : {}),
  };
}

/** Production reviewed-evidence lookup (#14225 PATH-17): fail-closed until a
 *  reviewed record exists for the matched production route + data class. */
export function resolveReviewedOpencodeEgressEvidence(
  input: ReviewedOpencodeEgressEvidenceInput,
): EngineDataEgressEvidence {
  return resolveReviewedOpencodeEgressEvidenceFrom(input, REVIEWED_OPENCODE_EGRESS_RECORDS);
}

/** TEST-ONLY fixture lookup (#14225): gated and confined by import census. */
export function resolveReviewedOpencodeEgressEvidenceForTest(
  input: ReviewedOpencodeEgressEvidenceInput,
  records: readonly ReviewedOpencodeEgressRecord[],
  routes: readonly OpencodeRoute[] = OPENCODE_PRODUCTION_ROUTES,
): EngineDataEgressEvidence {
  assertOpencodeTestEnvironment();
  return resolveReviewedOpencodeEgressEvidenceFrom(input, records, routes);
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
  registry?: ReviewedEngineRegistry;
}

/**
 * THE persisted-binding parse (#14221, #14225 review) shared by both
 * wrappers. Refuses typed when the persisted binding is absent/malformed,
 * is not OpenCode, carries an invalid authMode, lacks a workspaceId (no
 * caller substitution, ever), or its workspaceId differs from the run
 * context's binding workspaceId (check scope = action scope).
 */
export function readOpencodePersistedBinding(
  persisted: unknown,
  contextWorkspaceId: string | undefined,
): { authMode: OpencodeAuthMode; workspaceId: string } {
  const mismatch = () => opencodeError(
    "persisted run is not OpenCode-bound to this workspace",
    "opencode_binding_mismatch",
  );
  if (!persisted || typeof persisted !== "object" || !("binding" in persisted)) throw mismatch();
  const binding: unknown = (persisted as { binding: unknown }).binding;
  if (!binding || typeof binding !== "object") throw mismatch();
  const record = binding as { engineId?: unknown; authMode?: unknown; workspaceId?: unknown };
  if (record.engineId !== OPENCODE_ENGINE_ID) throw mismatch();
  if (record.authMode !== "byok" && record.authMode !== "model1") {
    throw opencodeError("persisted OpenCode auth mode is invalid", "opencode_auth_mode_invalid");
  }
  if (typeof record.workspaceId !== "string" || !record.workspaceId.trim()) throw mismatch();
  if (!contextWorkspaceId || record.workspaceId !== contextWorkspaceId) throw mismatch();
  return { authMode: record.authMode, workspaceId: record.workspaceId };
}

export interface OpencodeWrapperProvenanceInput {
  workflow: "conversation" | "routine";
  providerId: string;
  modelId: string;
  authMode: OpencodeAuthMode;
  dataClass: "synthetic" | "customer";
  now?: number;
}

export interface OpencodeWrapperProvenance {
  selection: EngineSelection;
  evidenceInput: ReviewedOpencodeEgressEvidenceInput;
}

/** Shared provenance derivation (#14225 PATH-17 review): both wrappers build
 *  the same EngineSelection/evidence-lookup shape; only workflow differs. */
export function buildOpencodeWrapperProvenance(
  input: OpencodeWrapperProvenanceInput,
): OpencodeWrapperProvenance {
  return {
    selection: {
      engineId: OPENCODE_ENGINE_ID,
      authMode: input.authMode,
      operation: "existing-run",
      workflow: input.workflow,
      dataClass: input.dataClass,
      requiredCapabilities: [],
      now: input.now ?? Date.now(),
    },
    evidenceInput: {
      providerId: input.providerId,
      modelId: input.modelId,
      authMode: input.authMode,
      dataClass: input.dataClass,
    },
  };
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
  const { selection, evidenceInput } = buildOpencodeWrapperProvenance({
    workflow: "conversation",
    providerId: options.runtime.providerId,
    modelId: options.runtime.modelId,
    authMode: binding.authMode,
    dataClass: runtime.dataClass ?? "synthetic",
  });
  const evidence = resolveReviewedOpencodeEgressEvidence(evidenceInput);
  yield* dispatchConversationEngineRun({
    repository: options.repository,
    factories: { opencode: factories.opencode },
    conversationId: options.conversationId,
    input: options.input,
    context: options.context,
    registry: options.registry,
    egress: { selection, evidence },
    eventSink: options.repository.appendEvent
      ? { appendEvent: options.repository.appendEvent.bind(options.repository) }
      : undefined,
  });
}
