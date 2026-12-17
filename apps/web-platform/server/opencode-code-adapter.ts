import type {
  EngineAdapter,
  EngineEvent,
  EngineInput,
  EngineRunContext,
  EngineRunStatus,
  NativeSessionReference,
} from "./agent-engine-contract";
import type {
  OpencodeAuthMode,
  OpencodeCredentialSource,
  OpencodeRoute,
  OpencodeRouteDecisionEvent,
  OpencodeRouteDenyReason,
} from "./opencode-route-config";
import {
  OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS,
  assertOpencodeTestEnvironment,
  buildOpencodeRouteDecisionEvent,
  isOpencodeRouteVerdict,
  normalizeOpencodeProviderId,
  opencodeError,
  type OpencodeRouteVerdict,
} from "./opencode-route-config";
import {
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeRuntimeLauncher,
  createOpencodeTenantRoots,
  eraseOpencodeTenantRoots,
  registerLiveOpencodeRun,
  stopLiveOpencodeRunsOnTenantRoot,
  unregisterLiveOpencodeRun,
  type OpencodeLauncher,
  type OpencodeRunProcess,
  type OpencodeTenantRoots,
} from "./opencode-launcher";
import type { AgentSandboxConfig } from "./agent-runner-sandbox-config";
import { denyReadRootsForTenantRoots, isBrandedOpencodeSandboxConfig } from "./opencode-sandbox";
import { warnSilentFallback } from "./observability";

export interface OpencodeCredentialLease {
  readonly accessToken: string;
  readonly expiresAt: number;
  readonly credentialSource: OpencodeCredentialSource;
  readonly providerId: string;
}

export function sanitizeOpencodeError(error: unknown): Error {
  const candidate = error as { code?: unknown } | null;
  const code = typeof candidate?.code === "string" && /^[a-z0-9_-]{1,64}$/i.test(candidate.code)
    ? candidate.code
    : "opencode_provider_error";
  return opencodeError("OpenCode provider request failed", code);
}

export function validateOpencodeEvent(event: EngineEvent, expectedRunId: string): EngineEvent {
  if (event.runId !== expectedRunId || !event.eventId || !Number.isInteger(event.sequence) || event.sequence < 1) {
    throw opencodeError("OpenCode event does not match the bound run", "opencode_event_invalid");
  }
  return event;
}

export interface OpencodeAuthProvider {
  mode: OpencodeAuthMode;
  acquire(): Promise<OpencodeCredentialLease>;
  refresh(): Promise<OpencodeCredentialLease>;
  logout(): Promise<void>;
}

export interface OpencodeAuthBoundary {
  readonly mode: OpencodeAuthMode;
  acquire(): Promise<OpencodeCredentialLease>;
  refresh(): Promise<OpencodeCredentialLease>;
  logout(): Promise<void>;
}

function isOpencodeAuthRecoveryError(error: unknown): boolean {
  const code = (error as { code?: unknown } | null)?.code;
  return code === "opencode_credential_expired"
    || code === "opencode_credentials_revoked"
    || code === "unauthorized"
    || code === "invalid_grant"
    || code === "revoked";
}

export async function runWithOpencodeRecovery<T>(
  auth: OpencodeAuthBoundary,
  operation: (lease: OpencodeCredentialLease) => Promise<T>,
): Promise<T> {
  let lease = await auth.acquire();
  try {
    return await operation(lease);
  } catch (error) {
    if (!isOpencodeAuthRecoveryError(error)) throw error;
    lease = await auth.refresh();
    return operation(lease);
  }
}

function normalizeAuthError(error: unknown): Error {
  const code = (error as { code?: unknown } | null)?.code;
  if (code === "invalid_grant" || code === "revoked" || code === "unauthorized") {
    return opencodeError("OpenCode credentials are revoked", "opencode_credentials_revoked");
  }
  return error instanceof Error ? error : new Error("OpenCode authentication failed");
}

function validateLease(lease: OpencodeCredentialLease): OpencodeCredentialLease {
  if (!Number.isFinite(lease.expiresAt) || lease.expiresAt <= Date.now()) {
    throw opencodeError("OpenCode credential lease expired", "opencode_credential_expired");
  }
  if (!lease.accessToken.trim()) {
    throw opencodeError("OpenCode credential lease is empty", "opencode_credential_invalid");
  }
  return lease;
}

/** Mode-stable credential seam (codex auth boundary mirror). */
export function createOpencodeAuthBoundary(provider: OpencodeAuthProvider): OpencodeAuthBoundary {
  const mode = provider.mode;
  let loggedOut = false;
  const assertStableMode = () => {
    if (provider.mode !== mode) {
      throw opencodeError("OpenCode auth mode changed during a session", "opencode_auth_mode_changed");
    }
  };
  const assertActive = () => {
    if (loggedOut) {
      throw opencodeError("OpenCode credentials have been logged out", "opencode_credentials_logged_out");
    }
  };
  return {
    mode,
    acquire: async () => {
      assertStableMode();
      assertActive();
      try { return validateLease(await provider.acquire()); } catch (error) { throw normalizeAuthError(error); }
    },
    refresh: async () => {
      assertStableMode();
      assertActive();
      try { return validateLease(await provider.refresh()); } catch (error) { throw normalizeAuthError(error); }
    },
    logout: async () => {
      assertStableMode();
      if (loggedOut) return;
      await provider.logout();
      loggedOut = true;
    },
  };
}

interface OpencodePartLike {
  id?: unknown;
  type?: unknown;
  text?: unknown;
  tokens?: { input?: unknown; output?: unknown };
  cost?: unknown;
}

/**
 * Translate one `opencode run --format json` stream (NDJSON lines, measured
 * against v2.5.1) into neutral EngineEvents. Unknown record types are
 * dropped without breaking sequence monotonicity; provider error text is
 * never forwarded (it may carry request detail).
 */
/** Hard cap on one partial NDJSON line (#14182): 1 MiB. A runaway stream
 *  must not grow the shared web process's heap without bound. */
export const OPENCODE_MAX_STREAM_LINE_CHARS = 1_048_576;

export interface TranslateOpencodeRunStreamOptions {
  /** Diagnostic seam for dropped records; default mirrors to Sentry (#14182). */
  onDiagnostic?: (error: unknown, extra: Record<string, unknown>) => void;
  maxLineChars?: number;
}

export async function* translateOpencodeRunStream(
  lines: AsyncIterable<string> | Iterable<string>,
  runId: string,
  options: TranslateOpencodeRunStreamOptions = {},
): AsyncIterable<EngineEvent> {
  const maxLineChars = options.maxLineChars ?? OPENCODE_MAX_STREAM_LINE_CHARS;
  const diagnostic = options.onDiagnostic ?? ((error, extra) => {
    warnSilentFallback(error, { feature: "opencode-harness", op: "stream-record-dropped", extra });
  });
  let sequence = 0;
  const emit = (payload: EngineEvent["payload"], anchor: string): EngineEvent => ({
    runId,
    eventId: `opencode:${anchor}:${++sequence}`,
    sequence,
    payload,
  });
  // Offset-tracked line buffer (#14182): `scanOffset` only moves forward —
  // no per-chunk rescan from 0, and the consumed prefix is sliced off ONCE
  // per chunk (not per line). The unconsumed tail is the partial line.
  let buffered = "";
  let scanOffset = 0;
  let discarding = false; // inside an overflowed line: drop until its newline
  const clampNumerics = (v: unknown): number =>
    typeof v === "number" && Number.isFinite(v) ? Math.max(0, v) : 0;
  const handleLine = function* (line: string): Generator<EngineEvent> {
    if (!line.trim()) return;
    let parsed: unknown;
    try { parsed = JSON.parse(line); } catch (error) {
      diagnostic(error, { runId, reason: "parse_failed" });
      return;
    }
    // null / non-object JSON lines are typed skips, never a throw (#14179).
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
      diagnostic(new Error("opencode stream record is not an object"), { runId, reason: "non_object_record" });
      return;
    }
    const record = parsed as { type?: unknown; part?: OpencodePartLike };
    const part = record.part ?? {};
    const anchor = typeof part.id === "string" && part.id ? part.id : String(record.type ?? "event");
    if (record.type === "text" && typeof part.text === "string") {
      yield emit({ type: "text", text: part.text }, anchor);
    } else if (record.type === "step_start" || record.type === "step-start") {
      yield emit({ type: "progress", message: "step_start" }, anchor);
    } else if (record.type === "step_finish" || record.type === "step-finish") {
      yield emit({
        type: "usage",
        usage: {
          native: [
            { unit: "input_tokens", value: clampNumerics(part.tokens?.input) },
            { unit: "output_tokens", value: clampNumerics(part.tokens?.output) },
          ],
          cost: typeof part.cost === "number" && Number.isFinite(part.cost)
            ? { provenance: "reported", amount: Math.max(0, part.cost), currency: "USD" }
            : { provenance: "unavailable" },
        },
      }, anchor);
    } else if (record.type === "error") {
      yield emit({ type: "error", code: "opencode_provider_error", retryable: false }, anchor);
    } else {
      // Unknown/retry records: no neutral event, but not silent (#14182).
      // Record TYPE only — never line content (may carry provider detail).
      diagnostic(new Error("opencode stream record dropped"), {
        runId, reason: "unknown_record_type", recordType: String(record.type ?? "none"),
      });
    }
  };
  const overflowEvent = (): EngineEvent => {
    const err = opencodeError("opencode stream line exceeded the size cap", "opencode_stream_overflow");
    diagnostic(err, { runId, reason: "line_too_long", maxLineChars });
    return emit({ type: "error", code: "opencode_stream_overflow", retryable: false }, "overflow");
  };
  for await (const raw of lines) {
    buffered += raw;
    let lineStart = 0;
    let searchFrom = scanOffset;
    for (;;) {
      // Length guard BEFORE scanning for a newline past the cap.
      if (!discarding && buffered.length - lineStart > maxLineChars) {
        const nl = buffered.indexOf("\n", lineStart);
        if (nl < 0 || nl - lineStart > maxLineChars) {
          yield overflowEvent();
          if (nl < 0) { discarding = true; buffered = ""; lineStart = 0; searchFrom = 0; break; }
          lineStart = nl + 1; searchFrom = lineStart; continue;
        }
      }
      const newline = discarding
        ? buffered.indexOf("\n", searchFrom)
        : buffered.indexOf("\n", searchFrom);
      if (newline < 0) break;
      if (discarding) {
        discarding = false;
        lineStart = newline + 1;
      } else {
        yield* handleLine(buffered.slice(lineStart, newline));
        lineStart = newline + 1;
      }
      searchFrom = lineStart;
    }
    // Single consumed-prefix slice per chunk; the remainder is a partial
    // line with no newline in it, so the next search resumes at its end.
    if (discarding) {
      buffered = "";
      scanOffset = 0;
    } else {
      buffered = buffered.slice(lineStart);
      scanOffset = buffered.length;
    }
  }
  if (!discarding && buffered.trim()) {
    if (buffered.length > maxLineChars) yield overflowEvent();
    else yield* handleLine(buffered);
  }
}

export interface OpencodeCodeAdapterTransport {
  start(context: EngineRunContext, input: EngineInput, lease: OpencodeCredentialLease): AsyncIterable<EngineEvent>;
  continue(context: EngineRunContext, session: NativeSessionReference, input: EngineInput, lease: OpencodeCredentialLease): AsyncIterable<EngineEvent>;
  cancel(context: EngineRunContext, session: NativeSessionReference, lease: OpencodeCredentialLease): Promise<"requested" | "confirmed">;
  reconcile(context: EngineRunContext, session: NativeSessionReference, lease: OpencodeCredentialLease): Promise<EngineRunStatus>;
  resumeFromCursor(context: EngineRunContext, cursor: string | null, lease: OpencodeCredentialLease): AsyncIterable<EngineEvent>;
  respondToApproval(context: EngineRunContext, requestId: string, decision: "allow" | "deny", lease: OpencodeCredentialLease): Promise<void>;
  /** Erase takes NO lease (#14178): deletion must not depend on a live credential. */
  erase(context: EngineRunContext, session: NativeSessionReference): Promise<"confirmed" | "unsupported">;
  dispose(): Promise<void>;
}

export interface OpencodeRunTransportOptions {
  /** Branded resolver verdict (#14182) — a plain route object is NOT accepted;
   *  spawn re-checks the brand and refuses forgeries typed, zero spawns. */
  verdict: OpencodeRouteVerdict;
  tenantBase: () => string;
  tenantKey: string;
  dataClass: "synthetic" | "customer";
  onRouteDecision?: (event: OpencodeRouteDecisionEvent) => void;
  /** Production launcher cwd (#14225): the runtime launcher builds itself. */
  cwd: string;
  /** Branded dispatch-built sandbox config (#14220/#14228): REQUIRED —
   *  absent or unbranded configs refuse at creation (fail-closed; the
   *  ForTest factory's injected-transport path is the only exemption).
   *  Spawn refuses unless denyRead covers every tenant root for THIS
   *  transport's tenantKey. SEC-F1 (#14228): no tenantRoots/rootsFor
   *  override seam exists — spawn/erase roots always derive inside this
   *  module from (tenantBase(), tenantKey); smuggled keys refuse typed. */
  sandboxConfig: AgentSandboxConfig;
}

export interface OpencodeRunTransportTestOptions extends Omit<OpencodeRunTransportOptions, "cwd"> {
  cwd?: string;
  /** TEST-ONLY: inject a fake launcher for one spawn (gated + census). */
  launcherFor?: (args: readonly string[], env: Record<string, string>, roots: OpencodeTenantRoots) => OpencodeLauncher;
}

function createOpencodeRunTransportInternal(
  options: OpencodeRunTransportTestOptions,
  launcherFor?: (args: readonly string[], env: Record<string, string>, roots: OpencodeTenantRoots) => OpencodeLauncher,
): OpencodeCodeAdapterTransport {
  // SEC-F1 (#14228): smuggled roots-override keys refuse at construction —
  // roots derive from (tenantBase(), tenantKey) only, so a fabricated
  // self-consistent (tenantKey, roots) pair can never bind here.
  if ("tenantRoots" in options || "rootsFor" in options) {
    throw opencodeError(
      "OpenCode transport forbids tenantRoots/rootsFor override seams",
      "opencode_test_seam_forbidden",
    );
  }
  if (!isBrandedOpencodeSandboxConfig(options.sandboxConfig)) {
    throw opencodeError(
      "OpenCode sandbox config is not a dispatch-built branded config",
      "opencode_sandbox_config_invalid",
    );
  }
  if (!launcherFor && (!options.cwd || !options.cwd.trim())) {
    throw opencodeError(
      "OpenCode transport requires a launcher cwd in production",
      "opencode_tenant_base_unconfigured",
    );
  }
  const route: OpencodeRoute = options.verdict?.route;
  const active = new Map<string, OpencodeRunProcess>();
  const lastSessionByRun = new Map<string, string>();

  const routeDecision = (
    context: EngineRunContext,
    lease: OpencodeCredentialLease,
    enabled: boolean,
    reason?: OpencodeRouteDenyReason,
  ) => options.onRouteDecision?.(buildOpencodeRouteDecisionEvent({
    route,
    dataClass: options.dataClass,
    credentialSource: lease.credentialSource,
    enabled,
    reason,
    tenantId: context.binding?.workspaceId,
    runId: context.runId,
  }));

  async function* spawn(
    context: EngineRunContext,
    input: EngineInput,
    lease: OpencodeCredentialLease,
    sessionId?: string,
  ): AsyncIterable<EngineEvent> {
    // Lease↔route binding + credential-shape + endpoint gates (#14180/#14177),
    // each emitting a DENIAL route-decision before refusing (#14180).
    const denySpawn = (reason: OpencodeRouteDenyReason, error: Error): never => {
      routeDecision(context, lease, false, reason);
      warnSilentFallback(error, {
        feature: "opencode-harness",
        op: "route-denied",
        extra: { reason, runId: context.runId, workspaceId: context.binding?.workspaceId },
      });
      throw error;
    };
    // Brand re-check (#14182): a forged verdict never spawns.
    if (!isOpencodeRouteVerdict(options.verdict)) {
      denySpawn("verdict_invalid", opencodeError("OpenCode route verdict is not a resolver-minted verdict", "opencode_route_verdict_invalid"));
    }
    if (
      normalizeOpencodeProviderId(lease.providerId) !== normalizeOpencodeProviderId(route.providerId) ||
      lease.credentialSource !== route.billingModel
    ) {
      denySpawn("lease_mismatch", opencodeError("OpenCode lease does not match the route provider/billing", "opencode_lease_mismatch"));
    }
    if (
      route.credentialShape === "env" &&
      !OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS.has(normalizeOpencodeProviderId(route.providerId))
    ) {
      denySpawn("credential_shape_env", opencodeError("OpenCode env-shape credential delivery is not gauntlet-approved for this provider", "opencode_credential_shape_env"));
    }
    if (route.credentialShape === "proxy" && !route.proxyBaseUrl) {
      denySpawn("credential_shape_env", opencodeError("OpenCode proxy route has no proxyBaseUrl configured", "opencode_proxy_unconfigured"));
    }
    // NOTE (#14182): the proxy endpoint assertion runs ONCE, in the launcher
    // spawn path (`createOpencodeLauncher` endpoint opt) — not again here.
    // Sandbox consumption (#14220/#14228): the deny-read gate runs BEFORE
    // the ALLOW route-decision (FIX-1/DI-F2) — a dispatch-built config must
    // deny-read EVERY tenant root for this tenantKey; a sibling tenant's
    // roots refuse through the DENY audit path, never after an ALLOW.
    // SEC-F1 (#14228): roots derive here from THIS transport's tenantKey —
    // never from a caller-supplied roots object — so the gate compares
    // denyRead against the derivation for the persisted tenant.
    const roots = createOpencodeTenantRoots(options.tenantBase(), options.tenantKey);
    const denyRead = options.sandboxConfig.filesystem.denyRead;
    if (!denyReadRootsForTenantRoots(roots).every((root) => denyRead.includes(root))) {
      denySpawn(
        "sandbox_deny_read_incomplete",
        opencodeError(
          "OpenCode sandbox denyRead does not cover every derived tenant root",
          "opencode_sandbox_deny_read_incomplete",
        ),
      );
    }
    routeDecision(context, lease, true);
    const args = buildOpencodeRunArgs({
      model: route.modelId, message: input.text, sessionId,
    });
    const env = buildOpencodeEnvironment(lease, route, roots);
    const launcher = launcherFor
      ? launcherFor(args, env, roots)
      : createOpencodeRuntimeLauncher({
          verdict: options.verdict,
          cwd: options.cwd!,
          environment: () => env,
          buildArgs: () => args,
          endpoint: route.proxyBaseUrl
            ? { url: route.proxyBaseUrl, allowedHosts: route.egressHosts }
            : undefined,
        });
    const proc = launcher.spawnRun();
    // Guarded registration (#14182): a second run for the same runId kills
    // the displaced predecessor instead of silently overwriting it.
    const displaced = active.get(context.runId);
    if (displaced && displaced !== proc) { displaced.kill(); unregisterLiveOpencodeRun(roots.tenantRoot, displaced); }
    active.set(context.runId, proc);
    registerLiveOpencodeRun(roots.tenantRoot, proc);
    let exited = false;
    proc.onExit((result) => {
      exited = true;
      // Delete only if still the registered instance (#14182).
      if (active.get(context.runId) === proc) active.delete(context.runId);
      unregisterLiveOpencodeRun(roots.tenantRoot, proc);
      if (result.kind === "exit" && result.code === 0) lastSessionByRun.delete(context.runId);
    });
    let lastSequence = 0;
    try {
      for await (const event of translateOpencodeRunStream(proc.stdout, context.runId)) {
        lastSequence = event.sequence;
        yield event;
      }
    } finally {
      // Consumer abandoned iteration: kill the subprocess (#14179).
      if (!exited) proc.kill();
    }
    const outcome = await proc.whenExit();
    if (outcome.kind === "spawn_error") {
      yield {
        runId: context.runId,
        eventId: `opencode:spawn:${lastSequence + 1}`,
        sequence: lastSequence + 1,
        payload: { type: "error", code: "opencode_spawn_failed", retryable: false },
      } as EngineEvent;
    }
  }

  return {
    start: (context, input, lease) => spawn(context, input, lease),
    continue: (context, session, input, lease) => spawn(context, input, lease, session.resumeHandle),
    cancel: async (context) => {
      const proc = active.get(context.runId);
      if (!proc) return "confirmed";
      proc.kill();
      return "requested";
    },
    reconcile: async (context) => (active.has(context.runId) ? "running" : "failed"),
    resumeFromCursor: async function* (context) {
      yield {
        runId: context.runId, eventId: "opencode:resume:1", sequence: 1,
        payload: { type: "error", code: "opencode_resume_unsupported", retryable: false },
      } as EngineEvent;
    },
    respondToApproval: async () => {
      throw opencodeError("OpenCode approvals are unsupported in v1; never auto-granted", "opencode_approval_unsupported");
    },
    erase: async (context) => {
      // Kill + await ALL live runs on this tenant root before deleting
      // (#14182): a sibling transport's run holding the session DB open
      // could resurrect transcripts (WAL rewrite) after a "confirmed" erase.
      const roots = createOpencodeTenantRoots(options.tenantBase(), options.tenantKey);
      await stopLiveOpencodeRunsOnTenantRoot(roots.tenantRoot);
      const proc = active.get(context.runId);
      if (proc) {
        proc.kill();
        await proc.whenExit();
        if (active.get(context.runId) === proc) active.delete(context.runId);
      }
      eraseOpencodeTenantRoots(roots);
      return "confirmed";
    },
    dispose: async () => {
      for (const proc of active.values()) proc.kill();
      active.clear();
    },
  };
}

/**
 * Production transport entry (#14225 PATH-13): branded verdict + branded
 * sandbox + required cwd; the runtime launcher is constructed internally
 * with no injectable `launcherFor` callback. A smuggled launcherFor key
 * refuses typed even through a JS cast.
 */
export function createOpencodeRunTransport(options: OpencodeRunTransportOptions): OpencodeCodeAdapterTransport {
  if ("launcherFor" in options) {
    throw opencodeError(
      "OpenCode production transport forbids a launcherFor seam",
      "opencode_test_seam_forbidden",
    );
  }
  return createOpencodeRunTransportInternal(options, undefined);
}

/** TEST-ONLY transport entry (#14225): retains the injectable launcher
 *  seam for fixtures, gated to VITEST / NODE_ENV=test. */
export function createOpencodeRunTransportForTest(
  options: OpencodeRunTransportTestOptions,
): OpencodeCodeAdapterTransport {
  assertOpencodeTestEnvironment();
  const { launcherFor, ...rest } = options;
  return createOpencodeRunTransportInternal(rest, launcherFor);
}

const brandedOpencodeCodeAdapters = new WeakSet<object>();

export type OpencodeCodeAdapter = EngineAdapter;

/** Adapter brand predicate (#14225 PATH-15/16): only adapters minted by
 *  `createOpencodeCodeAdapter` are branded; a rogue factory's plain object
 *  is refused by the reviewed adapter factory. */
export function isOpencodeCodeAdapter(value: unknown): value is OpencodeCodeAdapter {
  return typeof value === "object" && value !== null && brandedOpencodeCodeAdapters.has(value);
}

/** Neutral adapter wrapper (codex wrapper mirror): lease, validate, refresh-once. */
export function createOpencodeCodeAdapter(
  transport: OpencodeCodeAdapterTransport,
  auth: OpencodeAuthBoundary,
): EngineAdapter {
  async function* stream<T extends AsyncIterable<EngineEvent>>(load: (lease: OpencodeCredentialLease) => Promise<T>, runId: string): AsyncIterable<EngineEvent> {
    let lease: OpencodeCredentialLease;
    try { lease = await auth.acquire(); } catch (error) {
      warnSilentFallback(error, { feature: "opencode-harness", op: "lease-acquire", extra: { runId } });
      throw sanitizeOpencodeError(error);
    }
    let refreshed = false;
    let lastSequence = 0;
    while (true) {
      try {
        for await (const event of await load(lease)) {
          const validated = validateOpencodeEvent(event, runId);
          if (validated.sequence <= lastSequence) {
            throw opencodeError("OpenCode event sequence is stale or duplicated", "opencode_event_sequence_invalid");
          }
          lastSequence = validated.sequence;
          yield validated;
        }
        return;
      } catch (error) {
        if (!refreshed && lastSequence === 0 && isOpencodeAuthRecoveryError(error)) {
          try { lease = await auth.refresh(); } catch (refreshError) { throw sanitizeOpencodeError(refreshError); }
          refreshed = true;
          continue;
        }
        throw sanitizeOpencodeError(error);
      }
    }
  }
  const call = async <T>(operation: (lease: OpencodeCredentialLease) => Promise<T>): Promise<T> => {
    try {
      return await runWithOpencodeRecovery(auth, operation);
    } catch (error) { throw sanitizeOpencodeError(error); }
  };
  const adapter: OpencodeCodeAdapter = {
    start: (context, input) => stream(async (lease) => transport.start(context, input, lease), context.runId),
    continue: (context, session, input) => stream(async (lease) => transport.continue(context, session, input, lease), context.runId),
    cancel: async (context, session) => call((lease) => transport.cancel(context, session, lease)),
    reconcile: async (context, session) => call((lease) => transport.reconcile(context, session, lease)),
    resumeFromCursor: (context, cursor) => stream(async (lease) => transport.resumeFromCursor(context, cursor, lease), context.runId),
    respondToApproval: async (context, requestId, decision) => call((lease) => transport.respondToApproval(context, requestId, decision, lease)),
    // No lease acquisition (#14178): erasure must proceed when the
    // credential was revoked/deleted — the very state erase exists for.
    erase: async (context, session) => {
      try {
        return await transport.erase(context, session);
      } catch (error) { throw sanitizeOpencodeError(error); }
    },
    dispose: () => transport.dispose(),
  };
  brandedOpencodeCodeAdapters.add(adapter);
  return adapter;
}
