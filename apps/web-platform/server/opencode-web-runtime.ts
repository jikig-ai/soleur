import { composeReviewedEngineFactories } from "./agent-engine-adapter-composition";
import {
  createOpencodeAuthBoundary,
  createOpencodeCodeAdapter,
  createOpencodeRunTransport,
  createOpencodeRunTransportForTest,
  type OpencodeAuthBoundary,
  type OpencodeAuthProvider,
  type OpencodeCodeAdapterTransport,
} from "./opencode-code-adapter";
import type { EngineAdapter } from "./agent-engine-contract";
import type { EngineAdapterFactory } from "./agent-engine-adapter-factory";
import type { OpencodeRoute, OpencodeRouteDecisionEvent, OpencodeRouteDenyReason } from "./opencode-route-config";
import {
  OPENCODE_ENGINE_ID,
  OPENCODE_PRODUCTION_ROUTES,
  assertOpencodeTestEnvironment,
  buildOpencodeRouteDecisionEvent,
  normalizeOpencodeProviderId,
  opencodeError,
  resolveOpencodeRoute,
  resolveOpencodeRouteForTest,
} from "./opencode-route-config";
import {
  createOpencodeLauncherForTest,
  resolveOpencodeBinaryForTest,
} from "./opencode-launcher";
import { isBrandedOpencodeSandboxConfig } from "./opencode-sandbox";
import {
  createOpencodeByokProviderForUser,
  isBrandedOpencodeModel1Provider,
} from "./opencode-credential-provider";
import type { AgentSandboxConfig } from "./agent-runner-sandbox-config";
import { warnSilentFallback } from "./observability";
import type { OpencodeAuthMode } from "./opencode-route-config";

/**
 * Production options (#14188 Phase 1, #14219): no route table, binary
 * path, transport, spawn, adapter-construction, or credential-provider
 * injection. Production resolves only against `OPENCODE_PRODUCTION_ROUTES`
 * and the pin-only binary; smuggled keys are runtime-rejected typed.
 * Fixture injection lives on the internal options
 * (`OpencodeWebRuntimeInternalOptions`, ForTest factories only); the
 * dispatch-prepared path (`OpencodeWebRuntimePreparedOptions`) carries
 * only dispatch-minted branded artifacts (Model-1 lease, sandbox config).
 */
export interface OpencodeWebRuntimeOptions {
  userId: string;
  authMode: OpencodeAuthMode;
  /**
   * Resolution REQUEST by ids (#14182): the factory resolves
   * provider/model/billing(=authMode) against the production route table
   * through `resolveOpencodeRoute` before constructing anything.
   */
  providerId: string;
  modelId: string;
  /** Cohort flag gate: factory exists only when explicitly enabled.
   *  Absent/false ⇒ no opencode factory (flag-OFF posture, #14176). */
  enabled?: boolean;
  /** Founder-cap pre-check; absent ⇒ resolver denies for every billing model. */
  capWithinLimit?: boolean;
  /** REQUIRED (#14182): only explicit `false` means non-EU. */
  euTenant: boolean;
  runId?: string;
  /** Synthetic-only until Phase 5 criteria are recorded (default synthetic). */
  dataClass?: "synthetic" | "customer";
  tenantBase?: () => string;
  tenantKey?: string;
  cwd?: string;
  onRouteDecision?: (event: OpencodeRouteDecisionEvent) => void;
  workspaceId?: string;
  additionalFactories?: Readonly<Record<string, EngineAdapterFactory>>;
  /** Dispatch-built branded sandbox config (#14220); raw configs reject. */
  sandboxConfig?: AgentSandboxConfig;
}

/** Internal construction options: test-seam keys exist ONLY here. */
export interface OpencodeWebRuntimeInternalOptions extends OpencodeWebRuntimeOptions {
  routeTable?: readonly OpencodeRoute[];
  binaryPath?: string;
  transport?: OpencodeCodeAdapterTransport;
  byokProvider?: OpencodeAuthProvider;
  model1Provider?: OpencodeAuthProvider;
  createOpencode?: (transport: OpencodeCodeAdapterTransport, auth: OpencodeAuthBoundary) => EngineAdapter;
  /** Test seam: replace the node spawn used by the default launcher. */
  spawnImpl?: typeof import("child_process").spawn;
  // SEC-F1 (#14228): NO tenantRoots/rootsFor field here — roots derive
  // inside the transport from (tenantBase, tenantKey); smuggled keys are
  // runtime-rejected on every mode by assertNoProductionTestSeams.
}

/**
 * Prepared production options (#14219): the dispatch seam's own output —
 * public fields plus a dispatch-constructed BRANDED Model-1 provider
 * (derived-cap lease). Caller-supplied providers are not admitted here:
 * prepare builds the provider, this entry only verifies the brand.
 */
export interface OpencodeWebRuntimePreparedOptions extends OpencodeWebRuntimeOptions {
  model1Provider?: OpencodeAuthProvider;
  /** REQUIRED at runtime on the prepared path (#14228 F-01): dispatch-built
   *  branded sandbox config; absent/unbranded refuses at construction
   *  (typed `opencode_sandbox_config_invalid`, guard-first). */
  sandboxConfig?: AgentSandboxConfig;
}

export interface OpencodeWebBinding {
  engineId: string;
  authMode: string;
}

function routeUnavailable(reason: OpencodeRouteDenyReason): Error {
  return opencodeError(`OpenCode route unavailable (${reason})`, "opencode_route_unavailable", { reason });
}

/**
 * Production seam guard (#14188 Phase 1, #14219): runs FIRST, before
 * candidate lookup or transport construction. TypeScript removal alone
 * is bypassable by JS callers, so every fabrication key is runtime-
 * rejected typed per mode: production admits none; prepared admits only
 * a branded dispatch-minted Model-1 provider; test admits fixtures.
 * A raw (unbranded) sandboxConfig and a smuggled `opencode` factory are
 * refused on every path.
 */
function assertNoProductionTestSeams(
  options: OpencodeWebRuntimeInternalOptions,
  mode: "production" | "prepared" | "test",
): void {
  const seamForbidden = () => {
    throw opencodeError(
      "OpenCode production construction forbids fabrication seams",
      "opencode_test_seam_forbidden",
    );
  };
  // SEC-F1 (#14228): roots-override keys are refused on EVERY mode —
  // transport roots derive from (tenantBase, tenantKey) only.
  if ("tenantRoots" in options || "rootsFor" in options) seamForbidden();
  if (mode !== "test") {
    if (
      "routeTable" in options || "binaryPath" in options || "transport" in options ||
      "spawnImpl" in options || "createOpencode" in options || "byokProvider" in options
    ) {
      seamForbidden();
    }
    if (mode === "production" && "model1Provider" in options) seamForbidden();
    if (mode === "prepared" && "model1Provider" in options && !isBrandedOpencodeModel1Provider(options.model1Provider)) {
      seamForbidden();
    }
    assertNoSmuggledOpencodeFactory(options);
    // Fail-closed sandbox gate (#14228 F-01/FIX-1): production/prepared
    // construction REQUIRES a branded dispatch-built sandboxConfig —
    // absence refuses typed here, never spawns sandbox-free downstream.
    // The ForTest path (mode "test", injected transport) is the only
    // exemption; even there a present-but-unbranded config refuses below.
    if (options.sandboxConfig === undefined) {
      throw opencodeError(
        "OpenCode production construction requires a dispatch-built branded sandbox config",
        "opencode_sandbox_config_invalid",
      );
    }
  }
  if (options.sandboxConfig !== undefined && !isBrandedOpencodeSandboxConfig(options.sandboxConfig)) {
    seamForbidden();
  }
  if (mode === "test") assertNoSmuggledOpencodeFactory(options);
}

/** A caller-supplied `opencode` factory is refused on every construction path. */
function assertNoSmuggledOpencodeFactory(options: OpencodeWebRuntimeInternalOptions): void {
  if (options.additionalFactories && OPENCODE_ENGINE_ID in options.additionalFactories) {
    throw opencodeError(
      "OpenCode production construction forbids a caller-supplied opencode factory",
      "opencode_test_seam_forbidden",
    );
  }
}

/** ForTest gate (#14219): fixture construction refuses outside tests. */
function assertTestEnvironment(): void {
  assertOpencodeTestEnvironment();
}

/**
 * Factory wiring (codex-web-runtime mirror). Fail-closed at construction
 * through the ONE resolver (#14176): residency, founder cap, billing,
 * subscription denial, register state, qualification class, and
 * credential shape are all decided by `resolveOpencodeRoute`; the
 * credential mode is then selected exactly from the persisted mode —
 * never substituted. Every denial emits a route-decision event and a
 * Sentry warning before refusing (#14180).
 */
function createOpencodeWebEngineFactoriesInternal(
  options: OpencodeWebRuntimeInternalOptions,
  mode: "production" | "prepared" | "test",
): Partial<Record<string, EngineAdapterFactory>> {
  assertNoProductionTestSeams(options, mode);
  const dataClass = options.dataClass ?? "synthetic";
  const routeTable = mode === "test" ? (options.routeTable ?? OPENCODE_PRODUCTION_ROUTES) : OPENCODE_PRODUCTION_ROUTES;
  const candidate = routeTable.find(
    (r) =>
      normalizeOpencodeProviderId(r.providerId) === normalizeOpencodeProviderId(options.providerId) &&
      r.modelId === options.modelId &&
      r.billingModel === options.authMode,
  );
  const decision = (enabled: boolean, reason?: OpencodeRouteDenyReason) => {
    if (!options.onRouteDecision) return;
    if (candidate) {
      options.onRouteDecision(buildOpencodeRouteDecisionEvent({
        route: candidate, dataClass, credentialSource: options.authMode,
        enabled, reason, tenantId: options.workspaceId, runId: options.runId,
      }));
      return;
    }
    // No candidate row (route_missing): still emit ids/states, never secrets.
    options.onRouteDecision({
      feature: "opencode-harness", op: "route-decision", routeId: "unresolved",
      engineId: OPENCODE_ENGINE_ID, providerId: options.providerId, modelId: options.modelId,
      billingModel: options.authMode, registerCellState: "UNKNOWN",
      credentialSource: options.authMode, dataClass, enabled,
      ...(reason !== undefined ? { reason } : {}),
      ...(options.workspaceId ? { tenantId: options.workspaceId } : {}),
      ...(options.runId ? { runId: options.runId } : {}),
    });
  };
  if (options.enabled !== true) {
    decision(false, "flag_off");
    return composeReviewedEngineFactories({
      additionalFactories: options.additionalFactories,
    });
  }
  const resolution = mode === "test"
    ? resolveOpencodeRouteForTest(routeTable, {
        providerId: options.providerId,
        modelId: options.modelId,
        billingModel: options.authMode,
        euTenant: options.euTenant,
        capWithinLimit: options.capWithinLimit,
        dataClass,
      })
    : resolveOpencodeRoute({
        providerId: options.providerId,
        modelId: options.modelId,
        billingModel: options.authMode,
        euTenant: options.euTenant,
        capWithinLimit: options.capWithinLimit,
        dataClass,
      });
  if (!resolution.ok) {
    decision(false, resolution.reason);
    const error = routeUnavailable(resolution.reason);
    warnSilentFallback(error, {
      feature: "opencode-harness",
      op: "route-denied",
      extra: { reason: resolution.reason, providerId: options.providerId, workspaceId: options.workspaceId },
    });
    throw error;
  }
  const route = resolution.route;
  const auth = options.authMode === "byok"
    ? (options.byokProvider ?? createOpencodeByokProviderForUser(options.userId, route.providerId))
    : options.model1Provider;
  if (!auth) {
    decision(false, "route_missing");
    throw opencodeError("Model-1 OpenCode credentials are not configured", "opencode_model1_unconfigured");
  }
  if (auth.mode !== options.authMode) {
    decision(false, "lease_mismatch");
    throw opencodeError("OpenCode credential mode does not match persisted auth mode", "opencode_auth_mode_mismatch");
  }
  if (route.billingModel !== options.authMode) {
    decision(false, "lease_mismatch");
    throw opencodeError("OpenCode route billing model does not match persisted auth mode", "opencode_auth_mode_mismatch");
  }
  if (!options.transport && (!options.tenantBase || !options.cwd)) {
    decision(false, "route_missing");
    throw opencodeError("OpenCode tenant base and cwd must be configured", "opencode_tenant_base_unconfigured");
  }
  const endpoint = route.proxyBaseUrl
    ? { url: route.proxyBaseUrl, allowedHosts: route.egressHosts }
    : undefined;
  const transport = options.transport ?? (mode === "test"
    ? createOpencodeRunTransportForTest({
        verdict: resolution,
        tenantBase: options.tenantBase!,
        tenantKey: options.tenantKey ?? options.userId,
        dataClass,
        sandboxConfig: options.sandboxConfig!,
        onRouteDecision: options.onRouteDecision,
        cwd: options.cwd!,
        launcherFor: (args, env) => createOpencodeLauncherForTest({
          command: resolveOpencodeBinaryForTest({ binaryPath: options.binaryPath }),
          cwd: options.cwd!,
          environment: () => env,
          buildArgs: () => args,
          spawnImpl: options.spawnImpl,
          endpoint,
        }),
      })
    : createOpencodeRunTransport({
        verdict: resolution,
        tenantBase: options.tenantBase!,
        tenantKey: options.tenantKey ?? options.userId,
        dataClass,
        sandboxConfig: options.sandboxConfig!,
        onRouteDecision: options.onRouteDecision,
        cwd: options.cwd!,
      }));
  // Runtime-owned OpenCode registration (#14225 PATH-12): shared composition
  // refuses an opencode key; only this module attaches `factories.opencode`
  // after the resolver/verdict gates succeeded.
  const factories = composeReviewedEngineFactories({
    additionalFactories: options.additionalFactories,
  });
  const create = mode === "test"
    ? (options.createOpencode ?? createOpencodeCodeAdapter)
    : createOpencodeCodeAdapter;
  factories.opencode = () => create(transport, createOpencodeAuthBoundary(auth));
  return factories;
}

/** Production factory (#14188): production route table + pin-only binary only. */
export function createOpencodeWebEngineFactories(
  options: OpencodeWebRuntimeOptions,
): Partial<Record<string, EngineAdapterFactory>> {
  return createOpencodeWebEngineFactoriesInternal(options, "production");
}

/**
 * TEST-ONLY construction path (#14188 Phase 1, #14219): fixture route
 * table and binary injection for unit fixtures. Runtime-gated to a test
 * environment; production dispatch modules must never call this — the
 * production-seams suite pins both the gate and an import census.
 */
export function createOpencodeWebEngineFactoriesForTest(
  options: OpencodeWebRuntimeInternalOptions,
): Partial<Record<string, EngineAdapterFactory>> {
  assertTestEnvironment();
  return createOpencodeWebEngineFactoriesInternal(options, "test");
}

function resolveBindingAuthMode(binding: OpencodeWebBinding): OpencodeAuthMode {
  if (binding.engineId !== OPENCODE_ENGINE_ID) {
    throw opencodeError("persisted binding is not OpenCode", "opencode_binding_mismatch");
  }
  if (binding.authMode !== "byok" && binding.authMode !== "model1") {
    throw opencodeError("persisted OpenCode auth mode is invalid", "opencode_auth_mode_invalid");
  }
  return binding.authMode;
}

/** Build the OpenCode runtime from persisted binding metadata; never client-selected mode. */
export function createOpencodeWebEngineFactoriesForBinding(
  options: Omit<OpencodeWebRuntimeOptions, "authMode"> & { binding: OpencodeWebBinding },
): Partial<Record<string, EngineAdapterFactory>> {
  const authMode = resolveBindingAuthMode(options.binding);
  const { binding: _binding, ...runtime } = options;
  return createOpencodeWebEngineFactoriesInternal({ ...runtime, authMode }, "production");
}

/**
 * Prepared production entry (#14219): the ONLY path by which a Model-1
 * provider reaches construction — the dispatch seam constructs it from
 * the single derived cap snapshot and it arrives branded. Every other
 * fabrication key is rejected exactly as in production mode.
 */
export function createOpencodeWebEngineFactoriesForBindingPrepared(
  options: Omit<OpencodeWebRuntimePreparedOptions, "authMode"> & { binding: OpencodeWebBinding },
): Partial<Record<string, EngineAdapterFactory>> {
  const authMode = resolveBindingAuthMode(options.binding);
  const { binding: _binding, ...runtime } = options;
  return createOpencodeWebEngineFactoriesInternal(
    { ...runtime, authMode } as OpencodeWebRuntimeInternalOptions,
    "prepared",
  );
}

/** TEST-ONLY binding variant of `createOpencodeWebEngineFactoriesForTest`. */
export function createOpencodeWebEngineFactoriesForBindingForTest(
  options: Omit<OpencodeWebRuntimeInternalOptions, "authMode"> & { binding: OpencodeWebBinding },
): Partial<Record<string, EngineAdapterFactory>> {
  assertTestEnvironment();
  const authMode = resolveBindingAuthMode(options.binding);
  const { binding: _binding, ...runtime } = options;
  return createOpencodeWebEngineFactoriesInternal({ ...runtime, authMode }, "test");
}
