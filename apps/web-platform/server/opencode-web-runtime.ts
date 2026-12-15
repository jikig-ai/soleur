import { spawn } from "child_process";
import { composeReviewedEngineFactories } from "./agent-engine-adapter-composition";
import {
  createOpencodeRunTransport,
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
  buildOpencodeRouteDecisionEvent,
  normalizeOpencodeProviderId,
  opencodeError,
  resolveOpencodeRoute,
} from "./opencode-route-config";
import {
  createOpencodeLauncher,
  resolveOpencodeBinary,
  type OpencodeSpawnFn,
} from "./opencode-launcher";
import { createOpencodeByokProviderForUser } from "./opencode-credential-provider";
import { warnSilentFallback } from "./observability";
import type { OpencodeAuthMode } from "./opencode-route-config";

/**
 * Production options (#14188 Phase 1): no route table, no binary path.
 * Production resolves only against `OPENCODE_PRODUCTION_ROUTES` and the
 * pin-only binary; smuggled keys are runtime-rejected typed. Fixture
 * injection lives on `createOpencodeWebEngineFactoriesForTest` only.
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
  transport?: OpencodeCodeAdapterTransport;
  tenantBase?: () => string;
  tenantKey?: string;
  cwd?: string;
  onRouteDecision?: (event: OpencodeRouteDecisionEvent) => void;
  workspaceId?: string;
  byokProvider?: OpencodeAuthProvider;
  model1Provider?: OpencodeAuthProvider;
  additionalFactories?: Readonly<Record<string, EngineAdapterFactory>>;
  createOpencode?: (transport: OpencodeCodeAdapterTransport, auth: OpencodeAuthBoundary) => EngineAdapter;
  /** Test seam: replace the node spawn used by the default launcher. */
  spawnImpl?: typeof spawn;
}

export interface OpencodeWebBinding {
  engineId: string;
  authMode: string;
}

function routeUnavailable(reason: OpencodeRouteDenyReason): Error {
  return opencodeError(`OpenCode route unavailable (${reason})`, "opencode_route_unavailable", { reason });
}

/** Internal construction options: test-seam keys exist ONLY here. */
interface OpencodeWebRuntimeInternalOptions extends OpencodeWebRuntimeOptions {
  routeTable?: readonly OpencodeRoute[];
  binaryPath?: string;
}

/**
 * Production seam guard (#14188 Phase 1): runs FIRST, before candidate
 * lookup or transport construction. TypeScript removal alone is bypassable
 * by JS callers, so smuggled `routeTable`/`binaryPath` keys and a smuggled
 * `opencode` factory via `additionalFactories` fail typed here.
 */
function assertNoProductionTestSeams(options: OpencodeWebRuntimeInternalOptions): void {
  if ("routeTable" in options || "binaryPath" in options) {
    throw opencodeError(
      "OpenCode production construction forbids routeTable/binaryPath seams",
      "opencode_test_seam_forbidden",
    );
  }
  assertNoSmuggledOpencodeFactory(options);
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
  allowTestSeams: boolean,
): Partial<Record<string, EngineAdapterFactory>> {
  if (allowTestSeams) assertNoSmuggledOpencodeFactory(options);
  else assertNoProductionTestSeams(options);
  const dataClass = options.dataClass ?? "synthetic";
  const routeTable = options.routeTable ?? OPENCODE_PRODUCTION_ROUTES;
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
  const resolution = resolveOpencodeRoute(routeTable, {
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
  const spawnFn: OpencodeSpawnFn = (command, args, opts) => {
    const impl = options.spawnImpl ?? spawn;
    const child = impl(command, [...args], {
      cwd: opts.cwd,
      // Node's ProcessEnv typing requires NODE_ENV; the launcher's minimal
      // env deliberately omits it — cast once at this boundary only.
      env: opts.env as unknown as NodeJS.ProcessEnv,
      stdio: ["pipe", "pipe", "pipe"],
    });
    // Structural adaptation at the node boundary (no wholesale cast): the
    // real child's streams satisfy ChildProcessLike; only kill's signal
    // typing needs narrowing to NodeJS.Signals.
    return {
      stdin: child.stdin,
      stdout: child.stdout,
      stderr: child.stderr,
      kill: (signal) => child.kill(signal as NodeJS.Signals | undefined),
      once: child.once.bind(child),
      on: child.on.bind(child),
    };
  };
  const transport = options.transport ?? createOpencodeRunTransport({
    verdict: resolution,
    tenantBase: options.tenantBase!,
    tenantKey: options.tenantKey ?? options.userId,
    dataClass,
    onRouteDecision: options.onRouteDecision,
    launcherFor: (args, env) => createOpencodeLauncher({
      command: resolveOpencodeBinary({ binaryPath: options.binaryPath }),
      cwd: options.cwd!,
      environment: () => env,
      buildArgs: () => args,
      spawn: spawnFn,
      endpoint: route.proxyBaseUrl
        ? { url: route.proxyBaseUrl, allowedHosts: route.egressHosts }
        : undefined,
    }),
  });
  return composeReviewedEngineFactories({
    additionalFactories: options.additionalFactories,
    opencodeTransport: transport,
    opencodeAuth: auth,
    opencodeVerdict: resolution,
    createOpencode: options.createOpencode,
  });
}

/** Production factory (#14188): production route table + pin-only binary only. */
export function createOpencodeWebEngineFactories(
  options: OpencodeWebRuntimeOptions,
): Partial<Record<string, EngineAdapterFactory>> {
  return createOpencodeWebEngineFactoriesInternal(options, false);
}

/**
 * TEST-ONLY construction path (#14188 Phase 1): fixture route table and
 * binary injection for existing unit fixtures. Production dispatch modules
 * must never call this — the production-seams suite pins the public
 * factory's runtime rejection of the same keys.
 */
export function createOpencodeWebEngineFactoriesForTest(
  options: OpencodeWebRuntimeInternalOptions,
): Partial<Record<string, EngineAdapterFactory>> {
  return createOpencodeWebEngineFactoriesInternal(options, true);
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
  return createOpencodeWebEngineFactoriesInternal({ ...runtime, authMode }, false);
}

/** TEST-ONLY binding variant of `createOpencodeWebEngineFactoriesForTest`. */
export function createOpencodeWebEngineFactoriesForBindingForTest(
  options: Omit<OpencodeWebRuntimeInternalOptions, "authMode"> & { binding: OpencodeWebBinding },
): Partial<Record<string, EngineAdapterFactory>> {
  const authMode = resolveBindingAuthMode(options.binding);
  const { binding: _binding, ...runtime } = options;
  return createOpencodeWebEngineFactoriesInternal({ ...runtime, authMode }, true);
}
