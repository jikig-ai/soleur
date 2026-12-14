/**
 * OpenCode route eligibility chokepoint (ADR-349, Guard 1). Dependency-free
 * on purpose: the launcher, adapter, gauntlet census, and reviewed-engine
 * definitions all read route shape from here without pulling the agent graph.
 *
 * A route exists only when its register cell reads CONFIRMED, its provider
 * is not a subscription-billed (hosted Zen/Go) provider, residency allows
 * the tenant's data class, billing matches exactly (BYOK never falls back
 * to a Soleur key), and the founder-cap pre-check passes. Default deny:
 * every production route below is config-off — no cell is asserted
 * CONFIRMED by this module (register.md is the outside-the-commit anchor).
 */
import { deriveOpencodeCredentialEnvVars, type OpencodeCredentialRouteShape } from "./agent-auth-env-vars";

export const OPENCODE_ENGINE_ID = "opencode" as const;

/** Pinned runner-image binary (Dockerfile Stage 3; pin-agreement test). */
export const OPENCODE_BINARY_VERSION = "2.5.1" as const;
export const OPENCODE_BINARY_SHA256 =
  "44fb9fb3de611c98ea42a1f5b5fc016952044f69afafd392b86f867b64291def" as const;
export const OPENCODE_BINARY_PATH = "/usr/local/bin/opencode" as const;

/**
 * Subscription-billed / hosted provider ids, derived empirically by the
 * Phase 1 clean-HOME probe (exploration/opencode-adapter-design.md):
 * a clean HOME lists ONLY the hosted `opencode` provider, and the operator
 * profile carries the subscription provider `opencode-go`. These ids are
 * denied regardless of register state — no route may resolve to them.
 * DC-6: allowlist-by-route is the enforcement; this set is the probe-pinned
 * denial list the enumeration test holds.
 */
export const OPENCODE_SUBSCRIPTION_PROVIDER_IDS = Object.freeze([
  "opencode",
  "opencode-go",
] as const);

export type OpencodeBillingModel = "byok" | "model1";
export type OpencodeRegisterCellState =
  | "CONFIRMED" | "UNVERIFIED" | "SENT" | "EXCLUDED" | "UNKNOWN";
export type OpencodeCredentialShape = "env" | "proxy";
export type OpencodeCredentialSource = "byok" | "model1";

export interface OpencodeRoute {
  readonly routeId: string;
  readonly engineId: typeof OPENCODE_ENGINE_ID;
  readonly providerId: string;
  /** Full `provider/model#variant` string passed verbatim to `-m`. */
  readonly modelId: string;
  readonly billingModel: OpencodeBillingModel;
  readonly registerCellState: OpencodeRegisterCellState;
  readonly registerCellRef: string;
  readonly euEligible: boolean;
  readonly credentialEnvVar: string;
  readonly credentialShape: OpencodeCredentialShape;
  /** Exact egress hosts (no wildcards) for the provider/proxy leg. */
  readonly egressHosts: readonly string[];
  /** Loopback credential-injecting proxy base URL (proxy shape only). */
  readonly proxyBaseUrl?: string;
}

/**
 * Production route table mirroring exploration/routes-v0.md. Every row
 * starts config-off: register cells #1–#6 are SENT/UNVERIFIED (gate
 * 2026-12-28), #7 (DeepSeek API) is EXCLUDED for EU data, and the
 * Gemini/Vertex backstop is a documented surface with no register cell.
 * A cell flip changes exactly the flipped route's state, in the flipping PR.
 */
export const OPENCODE_PRODUCTION_ROUTES: readonly OpencodeRoute[] = Object.freeze([
  {
    routeId: "opencode-anthropic-model1",
    engineId: "opencode",
    providerId: "anthropic",
    modelId: "anthropic/claude-opus-fixture",
    billingModel: "model1",
    registerCellState: "UNVERIFIED",
    registerCellRef: "register#1",
    euEligible: true,
    credentialEnvVar: "ANTHROPIC_API_KEY",
    credentialShape: "proxy",
    egressHosts: ["api.anthropic.com"],
  },
  {
    routeId: "opencode-anthropic-byok",
    engineId: "opencode",
    providerId: "anthropic",
    modelId: "anthropic/claude-opus-fixture",
    billingModel: "byok",
    registerCellState: "UNVERIFIED",
    registerCellRef: "register#2",
    euEligible: true,
    credentialEnvVar: "ANTHROPIC_API_KEY",
    credentialShape: "env",
    egressHosts: ["api.anthropic.com"],
  },
  {
    routeId: "opencode-openai-model1",
    engineId: "opencode",
    providerId: "openai",
    modelId: "openai/gpt-fixture",
    billingModel: "model1",
    registerCellState: "UNVERIFIED",
    registerCellRef: "register#4",
    euEligible: true,
    credentialEnvVar: "OPENAI_API_KEY",
    credentialShape: "proxy",
    egressHosts: ["api.openai.com"],
  },
  {
    routeId: "opencode-openai-byok",
    engineId: "opencode",
    providerId: "openai",
    modelId: "openai/gpt-fixture",
    billingModel: "byok",
    registerCellState: "UNVERIFIED",
    registerCellRef: "register#3",
    euEligible: true,
    credentialEnvVar: "OPENAI_API_KEY",
    credentialShape: "env",
    egressHosts: ["api.openai.com"],
  },
  {
    routeId: "opencode-gemini-vertex-backstop",
    engineId: "opencode",
    providerId: "gemini-vertex",
    modelId: "gemini-vertex/gemini-fixture",
    billingModel: "model1",
    registerCellState: "UNKNOWN",
    registerCellRef: "documented-surface",
    euEligible: true,
    credentialEnvVar: "GOOGLE_APPLICATION_CREDENTIALS",
    credentialShape: "proxy",
    egressHosts: ["aiplatform.googleapis.com"],
  },
  {
    routeId: "opencode-xai-model1",
    engineId: "opencode",
    providerId: "xai",
    modelId: "xai/grok-fixture",
    billingModel: "model1",
    registerCellState: "UNVERIFIED",
    registerCellRef: "register#5",
    euEligible: false,
    credentialEnvVar: "XAI_API_KEY",
    credentialShape: "proxy",
    egressHosts: ["api.x.ai"],
  },
  {
    routeId: "opencode-xai-byok",
    engineId: "opencode",
    providerId: "xai",
    modelId: "xai/grok-fixture",
    billingModel: "byok",
    registerCellState: "UNVERIFIED",
    registerCellRef: "register#6",
    euEligible: false,
    credentialEnvVar: "XAI_API_KEY",
    credentialShape: "env",
    egressHosts: ["api.x.ai"],
  },
  {
    routeId: "opencode-deepseek-model1",
    engineId: "opencode",
    providerId: "deepseek",
    modelId: "deepseek/deepseek-fixture",
    billingModel: "model1",
    registerCellState: "EXCLUDED",
    registerCellRef: "register#7",
    euEligible: false,
    credentialEnvVar: "DEEPSEEK_API_KEY",
    credentialShape: "env",
    egressHosts: ["api.deepseek.com"],
  },
]);

export type OpencodeRouteDenyReason =
  | "route_missing"
  | "subscription_provider"
  | "register_unverified"
  | "residency"
  | "cap_exceeded";

export type OpencodeRouteResolution =
  | { ok: true; route: OpencodeRoute }
  | { ok: false; code: "opencode_route_unavailable"; reason: OpencodeRouteDenyReason };

export interface OpencodeRouteRequest {
  readonly providerId: string;
  readonly modelId: string;
  readonly billingModel: OpencodeBillingModel;
  /** EU tenant payloads may only dispatch to `euEligible` routes. */
  readonly euTenant?: boolean;
  /** Founder-cap pre-check result; absent means "not yet checked" = deny for Model 1. */
  readonly capWithinLimit?: boolean;
}

export function isSubscriptionProvider(providerId: string): boolean {
  return (OPENCODE_SUBSCRIPTION_PROVIDER_IDS as readonly string[]).includes(providerId);
}

export function resolveOpencodeRoute(
  routes: readonly OpencodeRoute[],
  request: OpencodeRouteRequest,
): OpencodeRouteResolution {
  const deny = (reason: OpencodeRouteDenyReason): OpencodeRouteResolution => ({
    ok: false, code: "opencode_route_unavailable", reason,
  });
  // DC-6 / FR2: a subscription-billed provider is denied by construction,
  // before any register reading — no such route exists to select.
  if (isSubscriptionProvider(request.providerId)) return deny("subscription_provider");
  const route = routes.find(
    (r) =>
      r.providerId === request.providerId &&
      r.modelId === request.modelId &&
      r.billingModel === request.billingModel &&
      r.engineId === OPENCODE_ENGINE_ID,
  );
  if (!route) return deny("route_missing");
  if (route.registerCellState !== "CONFIRMED") return deny("register_unverified");
  if (request.euTenant && !route.euEligible) return deny("residency");
  if (route.billingModel === "model1" && request.capWithinLimit !== true) return deny("cap_exceeded");
  if (route.billingModel === "byok" && request.capWithinLimit === false) return deny("cap_exceeded");
  return { ok: true, route };
}

/** Every route that would currently resolve — the FR2 enumeration surface. */
export function enumerateResolvableOpencodeRoutes(
  routes: readonly OpencodeRoute[],
): OpencodeRoute[] {
  return routes.filter(
    (r) =>
      !isSubscriptionProvider(r.providerId) &&
      r.registerCellState === "CONFIRMED",
  );
}

export { deriveOpencodeCredentialEnvVars };
export type { OpencodeCredentialRouteShape };

/** FR7 audit event, emitted pre-spawn. Carries ids and states, never secrets. */
export interface OpencodeRouteDecisionEvent {
  readonly feature: "opencode-harness";
  readonly op: "route-decision";
  readonly routeId: string;
  readonly engineId: typeof OPENCODE_ENGINE_ID;
  readonly providerId: string;
  readonly modelId: string;
  readonly billingModel: OpencodeBillingModel;
  readonly registerCellState: OpencodeRegisterCellState;
  readonly credentialSource: OpencodeCredentialSource;
  readonly dataClass: "synthetic" | "customer";
}

export function buildOpencodeRouteDecisionEvent(input: {
  route: OpencodeRoute;
  dataClass: "synthetic" | "customer";
  credentialSource: OpencodeCredentialSource;
  enabled: boolean;
}): OpencodeRouteDecisionEvent {
  void input.enabled;
  return {
    feature: "opencode-harness",
    op: "route-decision",
    routeId: input.route.routeId,
    engineId: OPENCODE_ENGINE_ID,
    providerId: input.route.providerId,
    modelId: input.route.modelId,
    billingModel: input.route.billingModel,
    registerCellState: input.route.registerCellState,
    credentialSource: input.credentialSource,
    dataClass: input.dataClass,
  };
}

/**
 * Exact-host egress assertion for a route's provider/proxy endpoint
 * (plan Phase 4.1, codex `assertCodexEndpoint` mirror). HTTPS on an
 * allowlisted host, or plain HTTP to a loopback host that is allowlisted
 * (the credential-injecting proxy leg is loopback by construction).
 */
export function assertOpencodeEndpoint(endpoint: string, allowedHosts: readonly string[]): string {
  try {
    const url = new URL(endpoint);
    const host = url.hostname.toLowerCase();
    const loopback = host === "127.0.0.1" || host === "localhost" || host === "::1";
    const schemeOk = url.protocol === "https:" || (loopback && url.protocol === "http:");
    if (!schemeOk || url.username || url.password || !allowedHosts.some((h) => h.toLowerCase() === host)) {
      throw new Error("opencode egress denied");
    }
    return url.toString();
  } catch {
    throw Object.assign(new Error("opencode egress denied"), { code: "opencode_egress_denied" });
  }
}
