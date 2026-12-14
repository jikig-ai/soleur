import { spawn } from "child_process";
import { composeReviewedEngineFactories } from "./agent-engine-adapter-composition";
import {
  createOpencodeAuthBoundary,
  createOpencodeCodeAdapter,
  createOpencodeRunTransport,
  type OpencodeAuthBoundary,
  type OpencodeAuthMode,
  type OpencodeAuthProvider,
  type OpencodeCodeAdapterTransport,
} from "./opencode-code-adapter";
import type { EngineAdapter } from "./agent-engine-contract";
import type { EngineAdapterFactory } from "./agent-engine-adapter-factory";
import type { OpencodeRoute, OpencodeRouteDecisionEvent } from "./opencode-route-config";
import { isSubscriptionProvider } from "./opencode-route-config";
import {
  createOpencodeLauncher,
  resolveOpencodeBinary,
} from "./opencode-launcher";
import { createOpencodeByokProviderForUser } from "./opencode-credential-provider";

export interface OpencodeWebRuntimeOptions {
  userId: string;
  authMode: OpencodeAuthMode;
  /** A route already resolved enabled by opencode-route-config (Guard 1). */
  route: OpencodeRoute;
  /** Synthetic-only until Phase 5 criteria are recorded (default synthetic). */
  dataClass?: "synthetic" | "customer";
  transport?: OpencodeCodeAdapterTransport;
  tenantBase?: () => string;
  tenantKey?: string;
  cwd?: string;
  onRouteDecision?: (event: OpencodeRouteDecisionEvent) => void;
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

function routeUnavailable(reason: string): Error {
  return Object.assign(new Error(`OpenCode route unavailable (${reason})`), {
    code: "opencode_route_unavailable",
    reason,
  });
}

/**
 * Factory wiring (codex-web-runtime mirror). Fail-closed at construction:
 * a non-CONFIRMED or subscription-provider route cannot build a factory,
 * customer data class is refused until Phase 5, and the credential mode
 * is selected exactly from the persisted mode — never substituted.
 */
export function createOpencodeWebEngineFactories(
  options: OpencodeWebRuntimeOptions,
): Partial<Record<string, EngineAdapterFactory>> {
  if ((options.dataClass ?? "synthetic") === "customer") {
    throw Object.assign(new Error("OpenCode customer-data qualification is unavailable until Phase 5 gates pass"), {
      code: "opencode_qualification_customer_unavailable",
    });
  }
  if (isSubscriptionProvider(options.route.providerId)) {
    throw routeUnavailable("subscription_provider");
  }
  if (options.route.registerCellState !== "CONFIRMED") {
    throw routeUnavailable("register_unverified");
  }
  const auth = options.authMode === "byok"
    ? (options.byokProvider ?? createOpencodeByokProviderForUser(options.userId, options.route.providerId))
    : options.model1Provider;
  if (!auth) {
    throw Object.assign(new Error("Model-1 OpenCode credentials are not configured"), {
      code: "opencode_model1_unconfigured",
    });
  }
  if (auth.mode !== options.authMode) {
    throw Object.assign(new Error("OpenCode credential mode does not match persisted auth mode"), {
      code: "opencode_auth_mode_mismatch",
    });
  }
  const transport = options.transport ?? createOpencodeRunTransport({
    route: options.route,
    tenantBase: options.tenantBase ?? (() => "/tmp"),
    tenantKey: options.tenantKey ?? options.userId,
    cwd: options.cwd,
    dataClass: options.dataClass ?? "synthetic",
    onRouteDecision: options.onRouteDecision,
    launcherFor: (args, env) => createOpencodeLauncher({
      command: resolveOpencodeBinary(),
      cwd: options.cwd ?? "/tmp",
      environment: () => env,
      buildArgs: () => args,
      spawn: (options.spawnImpl ?? spawn) as never,
    }),
  });
  return composeReviewedEngineFactories({
    additionalFactories: options.additionalFactories,
    opencodeTransport: transport,
    opencodeAuth: auth,
    createOpencode: options.createOpencode,
  });
}

/** Build the OpenCode runtime from persisted binding metadata; never client-selected mode. */
export function createOpencodeWebEngineFactoriesForBinding(
  options: Omit<OpencodeWebRuntimeOptions, "authMode"> & { binding: OpencodeWebBinding },
): Partial<Record<string, EngineAdapterFactory>> {
  if (options.binding.engineId !== "opencode") {
    throw Object.assign(new Error("persisted binding is not OpenCode"), { code: "opencode_binding_mismatch" });
  }
  if (options.binding.authMode !== "byok" && options.binding.authMode !== "model1") {
    throw Object.assign(new Error("persisted OpenCode auth mode is invalid"), { code: "opencode_auth_mode_invalid" });
  }
  const authMode = options.binding.authMode;
  const { binding, ...runtime } = options;
  return createOpencodeWebEngineFactories({ ...runtime, authMode });
}

export { createOpencodeCodeAdapter };
