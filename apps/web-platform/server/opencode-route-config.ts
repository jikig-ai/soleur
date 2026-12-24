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

/** The ONE auth-mode union (#14181): billing model and credential source are
 *  the same "byok" | "model1" vocabulary, spelled once here. */
export type OpencodeAuthMode = "byok" | "model1";

/** Shared auth-mode validation (#14225 review): one predicate for every
 *  persisted-binding/identity reader instead of duplicated literal checks. */
export function assertOpencodeAuthMode(value: unknown): asserts value is OpencodeAuthMode {
  if (value !== "byok" && value !== "model1") {
    throw opencodeError("persisted OpenCode auth mode is invalid", "opencode_auth_mode_invalid");
  }
}
export type OpencodeCredentialShape = "env" | "proxy";
export type OpencodeBillingModel = OpencodeAuthMode;
export type OpencodeCredentialSource = OpencodeAuthMode;
export type OpencodeRegisterCellState =
  | "CONFIRMED" | "UNVERIFIED" | "SENT" | "EXCLUDED" | "UNKNOWN";
/** Typed coded error (#14181) — replaces `Object.assign(Error,{code})` casts. */
export interface OpencodeCodedError extends Error {
  readonly code: string;
}

export function opencodeError(
  message: string,
  code: string,
  extra?: Record<string, unknown>,
): OpencodeCodedError {
  return Object.assign(new Error(message), { code }, extra) as OpencodeCodedError;
}

/** Shared test-environment gate (#14225): ForTest helpers refuse outside
 *  VITEST / NODE_ENV=test. Lives in this dependency-free module because the
 *  route resolver, launcher, transport, and runtime all gate test seams. */
export function assertOpencodeTestEnvironment(): void {
  if (process.env.VITEST || process.env.NODE_ENV === "test") return;
  throw opencodeError(
    "OpenCode ForTest helpers are test-only",
    "opencode_test_seam_forbidden",
  );
}

/** True only for errors minted by {@link opencodeError} (`opencode_*` code) —
 *  foreign coded errors (crypto, Node) are NOT rethrown verbatim by callers. */
export function isOpencodeCodedError(error: unknown): error is OpencodeCodedError {
  return (
    error instanceof Error &&
    typeof (error as unknown as { code?: unknown }).code === "string" &&
    ((error as unknown as { code: string }).code).startsWith("opencode_")
  );
}

/** Provider ids compare case/whitespace-insensitively (#14180). */
export function normalizeOpencodeProviderId(providerId: string): string {
  return providerId.trim().toLowerCase();
}

/**
 * Providers whose REAL-sandbox gauntlet has proven env-shape credential
 * delivery safe (DC-5). Empty until a per-provider gauntlet record exists —
 * the real-sandbox arm is NOT RUN (design doc), so env shape fails closed
 * at the resolver and only proxy-shape routes can construct (#14177).
 */
export const OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS: ReadonlySet<string> = new Set<string>();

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
const OPENCODE_PRODUCTION_ROUTE_ROWS: readonly OpencodeRoute[] = [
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
  // `opencode-xai-byok` (register#6) intentionally ABSENT (#14181): the
  // keys API (`POST /api/keys`) accepts only anthropic/openai providers, so
  // an xAI BYOK row has no write path when #6 confirms. Re-add the row in
  // the PR that teaches the keys API `provider=xai` (recorded in the
  // adapter design doc).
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
  // Stage-1 PR B (#14404, W03; updated 2026-12-22 per founder-approved CTO T48
  // & CLO L1/L3 re-audit): synthetic OpenRouter BYOK route shape targeting GA
  // MIT open weights natively bundled in OpenCode v2.5.1, pinned strictly to
  // Google Vertex Verified ZDR (`google-vertex/global`, zero DeepSeek PRC API).
  // Remains strictly config-off (UNVERIFIED, non-EU, env-shape fails closed
  // until broker + post-2027-01-10 OpenRouter DPA check + exact-host
  // qualification pass in PR C/D; zero Phase-1 vendor outreach).
  {
    routeId: "opencode-openrouter-byok",
    engineId: "opencode",
    providerId: "openrouter",
    modelId: "openrouter/deepseek/deepseek-v4.1-flash",
    billingModel: "byok",
    registerCellState: "UNVERIFIED",
    registerCellRef: "openrouter-register#1",
    euEligible: false,
    credentialEnvVar: "OPENROUTER_API_KEY",
    credentialShape: "env",
    egressHosts: ["openrouter.ai"],
  },
];

export const OPENCODE_PRODUCTION_ROUTES: readonly OpencodeRoute[] = Object.freeze(
  OPENCODE_PRODUCTION_ROUTE_ROWS.map((r) => Object.freeze({ ...r, egressHosts: Object.freeze([...r.egressHosts]) })),
);

/** Deep-freeze invariant (#14225): rows and egressHosts are frozen above —
 *  array-only freezing left registerCellState/euEligible writable in-process. */

export type OpencodeRouteDenyReason =
  | "route_missing"
  | "route_shape_invalid"
  | "subscription_provider"
  | "register_unverified"
  | "residency"
  | "cap_exceeded"
  | "fixture_model"
  | "credential_shape_env"
  | "qualification_unavailable"
  | "lease_mismatch"
  | "flag_off"
  | "sandbox_deny_read_incomplete"
  | "verdict_invalid";

/**
 * Branded allow-verdict (#14182): only an object minted by
 * `resolveOpencodeRoute` is a member of the brand set — a caller-fabricated
 * `{ok:true, route}` look-alike (spread, literal, JSON) is not, so the
 * transport/composition cannot be handed a forged enablement.
 */
declare const opencodeVerdictBrand: unique symbol;
export type OpencodeRouteVerdict = { ok: true; route: OpencodeRoute } & {
  readonly [opencodeVerdictBrand]: "opencode-route-verdict";
};
const brandedVerdicts = new WeakSet<object>();
const OPENCODE_VERDICT_BRAND_VALUE = Symbol("opencode-route-verdict") as typeof opencodeVerdictBrand;

export function isOpencodeRouteVerdict(value: unknown): value is OpencodeRouteVerdict {
  return typeof value === "object" && value !== null && brandedVerdicts.has(value);
}

export function assertOpencodeRouteVerdict(value: unknown): asserts value is OpencodeRouteVerdict {
  if (!isOpencodeRouteVerdict(value)) {
    throw opencodeError("OpenCode route verdict is not a resolver-minted verdict", "opencode_route_verdict_invalid");
  }
}

/**
 * Adapter brand (#14225 PATH-15/16): lives beside the dependency-free
 * route-config leaf so the shared adapter factory can check it without
 * importing the OpenCode adapter's launcher/child_process graph. The mint
 * call is confined by census to opencode-code-adapter.ts; only the
 * predicate is imported by the factory.
 */
const brandedOpencodeCodeAdapters = new WeakSet<object>();

export function brandOpencodeCodeAdapter(adapter: object): void {
  brandedOpencodeCodeAdapters.add(adapter);
}

export function isOpencodeCodeAdapter(value: unknown): boolean {
  return typeof value === "object" && value !== null && brandedOpencodeCodeAdapters.has(value);
}

/** Route-to-proxy-endpoint mapping shared by production and ForTest launcher paths. */
export function opencodeProxyEndpoint(
  route: OpencodeRoute,
): { url: string; allowedHosts: readonly string[] } | undefined {
  return route.proxyBaseUrl
    ? { url: route.proxyBaseUrl, allowedHosts: route.egressHosts }
    : undefined;
}

/** Shared route-identity predicate (#14225 review): resolver, transport
 *  candidate lookup, and reviewed-evidence lookup all match the same row. */
export function matchesOpencodeRouteIdentity(
  route: OpencodeRoute,
  input: { providerId: string; modelId: string; billingModel: OpencodeBillingModel },
): boolean {
  return (
    normalizeOpencodeProviderId(route.providerId) === normalizeOpencodeProviderId(input.providerId) &&
    route.modelId === input.modelId &&
    route.billingModel === input.billingModel &&
    route.engineId === OPENCODE_ENGINE_ID
  );
}

export type OpencodeRouteResolution =
  | OpencodeRouteVerdict
  | { ok: false; code: "opencode_route_unavailable"; reason: OpencodeRouteDenyReason };

export interface OpencodeRouteRequest {
  readonly providerId: string;
  readonly modelId: string;
  readonly billingModel: OpencodeBillingModel;
  /**
   * REQUIRED (#14182): EU tenant payloads may only dispatch to `euEligible`
   * routes. Only explicit `false` means non-EU; omission (`undefined` at
   * runtime) denies with the residency reason — fail-closed.
   */
  readonly euTenant: boolean;
  /** Founder-cap pre-check result; absent means "not yet checked" = deny
   *  for ALL billing models (#14180) — an absent hook never passes uncapped. */
  readonly capWithinLimit?: boolean;
  /** Absent means synthetic (the only qualified class today). */
  readonly dataClass?: "synthetic" | "customer";
}

export function isSubscriptionProvider(providerId: string): boolean {
  const normalized = normalizeOpencodeProviderId(providerId);
  return OPENCODE_SUBSCRIPTION_PROVIDER_IDS.some(
    (id) => normalizeOpencodeProviderId(id) === normalized,
  );
}

/** Fixture modelIds are inert placeholders: refused on any enabled route so
 *  a CONFIRMED flip can never strand sessions on a `-fixture` string (#14180). */
export function isFixtureOpencodeModelId(modelId: string): boolean {
  return !modelId.trim() || /-fixture(?:$|#)/.test(modelId);
}

/** Process variables a credential lease must never overwrite in the launcher env. */
export const OPENCODE_RESERVED_ENV_VARS: ReadonlySet<string> = new Set([
  "PATH", "HOME", "NODE_OPTIONS", "NODE_PATH", "OPENCODE_BIN", "OPENCODE_CONFIG",
  "OPENCODE_CONFIG_CONTENT", "OPENCODE_CONFIG_DIR",
]);

/**
 * Every applicable deny check for a FOUND route, in resolver order
 * (#14222). Single check list shared by `resolveOpencodeRoute` (primary =
 * first blocker) and `enumerateOpencodeEligibility` (full blocker list),
 * so enumeration cannot drift from the factory gate.
 */
function collectOpencodeRouteBlockers(
  route: OpencodeRoute,
  request: OpencodeRouteRequest,
): OpencodeRouteDenyReason[] {
  const blockers: OpencodeRouteDenyReason[] = [];
  const providerId = normalizeOpencodeProviderId(request.providerId);
  const modelProvider = request.modelId.split("/")[0];
  if (
    !request.modelId.includes("/") ||
    normalizeOpencodeProviderId(modelProvider) !== providerId ||
    !/^[A-Z][A-Z0-9_]*$/.test(route.credentialEnvVar) ||
    OPENCODE_RESERVED_ENV_VARS.has(route.credentialEnvVar) ||
    route.credentialEnvVar.startsWith("LD_") ||
    route.credentialEnvVar.startsWith("DYLD_")
  ) {
    blockers.push("route_shape_invalid");
  }
  if (route.registerCellState !== "CONFIRMED") blockers.push("register_unverified");
  if (request.dataClass === "customer") blockers.push("qualification_unavailable");
  if (isFixtureOpencodeModelId(route.modelId) || isFixtureOpencodeModelId(request.modelId)) {
    blockers.push("fixture_model");
  }
  // Fail-closed residency (#14182): only an explicit boolean is a residency
  // statement. `undefined` (omitted) denies; `true` denies EU-ineligible
  // routes; only explicit `false` means non-EU and may use them.
  if (request.euTenant !== true && request.euTenant !== false) blockers.push("residency");
  else if (request.euTenant && !route.euEligible) blockers.push("residency");
  if (request.capWithinLimit !== true) blockers.push("cap_exceeded");
  if (
    route.credentialShape === "env" &&
    !OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS.has(providerId)
  ) {
    blockers.push("credential_shape_env");
  }
  return blockers;
}

type OpencodeRouteMatch =
  | { ok: true; route: OpencodeRoute }
  | { ok: false; code: "opencode_route_unavailable"; reason: OpencodeRouteDenyReason };

/**
 * Module-private matching core (#14225): resolver and eligibility
 * enumeration both call this single check list, but only the resolver
 * wrapper mints a branded verdict. `enumerateOpencodeEligibility` never
 * receives a verdict.
 */
function matchOpencodeRoute(
  routes: readonly OpencodeRoute[],
  request: OpencodeRouteRequest,
): OpencodeRouteMatch {
  const deny = (reason: OpencodeRouteDenyReason): OpencodeRouteMatch => ({
    ok: false, code: "opencode_route_unavailable", reason,
  });
  // DC-6 / FR2: a subscription-billed provider is denied by construction,
  // before any register reading — no such route exists to select.
  if (isSubscriptionProvider(request.providerId)) return deny("subscription_provider");
  if (!request.modelId.trim()) return deny("fixture_model");
  const route = routes.find((r) => matchesOpencodeRouteIdentity(r, request));
  if (!route) return deny("route_missing");
  // Shared check list (#14222): primary reason is the first blocker, in
  // resolver order (shape, register, qualification, fixture, residency,
  // cap, credential shape).
  const blockers = collectOpencodeRouteBlockers(route, request);
  if (blockers.length > 0) return deny(blockers[0]!);
  return { ok: true, route };
}

/** Mint a branded verdict from a private matching core result. */
function mintOpencodeRouteVerdict(match: { ok: true; route: OpencodeRoute }): OpencodeRouteVerdict {
  const verdict = {
    ok: true,
    route: match.route,
    [OPENCODE_VERDICT_BRAND_VALUE]: "opencode-route-verdict",
  } as OpencodeRouteVerdict;
  brandedVerdicts.add(verdict);
  return verdict;
}

function resolveOpencodeRouteFromTable(
  routes: readonly OpencodeRoute[],
  request: OpencodeRouteRequest,
): OpencodeRouteResolution {
  const match = matchOpencodeRoute(routes, request);
  if (!match.ok) return match;
  return mintOpencodeRouteVerdict(match);
}

/**
 * THE Guard 1 mechanism (#14176, #14225): residency + cap + billing +
 * subscription + register + qualification + credential shape in one
 * resolver. Production resolves ONLY against the frozen production table;
 * the caller-table parameter is gone, so no production caller can mint a
 * verdict from a fabricated table (#14225 PATH-11).
 */
export function resolveOpencodeRoute(request: OpencodeRouteRequest): OpencodeRouteResolution {
  return resolveOpencodeRouteFromTable(OPENCODE_PRODUCTION_ROUTES, request);
}

/** TEST-ONLY fixture resolver (#14225): gated to VITEST / NODE_ENV=test
 *  and confined by an import census over `server/` and `app/`. */
export function resolveOpencodeRouteForTest(
  routes: readonly OpencodeRoute[],
  request: OpencodeRouteRequest,
): OpencodeRouteResolution {
  assertOpencodeTestEnvironment();
  return resolveOpencodeRouteFromTable(routes, request);
}

/** Per-route eligibility row (#14188 Phase 6, #14222): ids/states/reasons only. */
export interface OpencodeRouteEligibility {
  readonly routeId: string;
  readonly providerId: string;
  readonly modelId: string;
  readonly billingModel: OpencodeBillingModel;
  readonly registerCellState: OpencodeRegisterCellState;
  readonly eligible: boolean;
  /** Primary (first-match) deny reason; present only on ineligible rows. */
  readonly reason?: OpencodeRouteDenyReason;
  /** ALL applicable deny reasons, resolver order; empty when eligible. */
  readonly blockers: readonly OpencodeRouteDenyReason[];
}

/**
 * Per-route eligibility enumeration computed row-by-row through the
 * module-private matching core — the single check list, so enumeration
 * cannot drift from the factory gate (#14188 Phase 6), and it never mints
 * or returns a branded verdict (#14225).
 */
export function enumerateOpencodeEligibility(
  routes: readonly OpencodeRoute[],
  ctx: { euTenant: boolean; capWithinLimit?: boolean; dataClass?: "synthetic" | "customer" },
): OpencodeRouteEligibility[] {
  return routes.map((r) => {
    const request: OpencodeRouteRequest = {
      providerId: r.providerId,
      modelId: r.modelId,
      billingModel: r.billingModel,
      euTenant: ctx.euTenant,
      capWithinLimit: ctx.capWithinLimit,
      dataClass: ctx.dataClass,
    };
    const resolution = matchOpencodeRoute(routes, request);
    if (resolution.ok) {
      return {
        routeId: r.routeId, providerId: r.providerId, modelId: r.modelId,
        billingModel: r.billingModel, registerCellState: r.registerCellState,
        eligible: true, blockers: [],
      };
    }
    const collected = collectOpencodeRouteBlockers(r, request);
    const blockers = collected.includes(resolution.reason)
      ? collected
      : [resolution.reason, ...collected];
    return {
      routeId: r.routeId, providerId: r.providerId, modelId: r.modelId,
      billingModel: r.billingModel, registerCellState: r.registerCellState,
      eligible: false, reason: resolution.reason, blockers,
    };
  });
}

/** FR7 audit event, emitted pre-spawn on ALLOW and on DENY (#14180).
 *  Carries ids and states, never secrets. `enabled` records the decision
 *  (no longer voided); `reason` is present on denials only. */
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
  readonly enabled: boolean;
  readonly reason?: OpencodeRouteDenyReason;
  readonly tenantId?: string;
  readonly runId?: string;
}

export function buildOpencodeRouteDecisionEvent(input: {
  route: OpencodeRoute;
  dataClass: "synthetic" | "customer";
  credentialSource: OpencodeCredentialSource;
  enabled: boolean;
  reason?: OpencodeRouteDenyReason;
  tenantId?: string;
  runId?: string;
}): OpencodeRouteDecisionEvent {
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
    enabled: input.enabled,
    ...(input.reason !== undefined ? { reason: input.reason } : {}),
    ...(input.tenantId ? { tenantId: input.tenantId } : {}),
    ...(input.runId ? { runId: input.runId } : {}),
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
    throw opencodeError("opencode egress denied", "opencode_egress_denied");
  }
}
