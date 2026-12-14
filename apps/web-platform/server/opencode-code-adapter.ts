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
  assertOpencodeEndpoint,
  buildOpencodeRouteDecisionEvent,
  normalizeOpencodeProviderId,
  opencodeError,
} from "./opencode-route-config";
import {
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeTenantRoots,
  eraseOpencodeTenantRoots,
  type OpencodeLauncher,
  type OpencodeRunProcess,
  type OpencodeTenantRoots,
} from "./opencode-launcher";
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
export async function* translateOpencodeRunStream(
  lines: AsyncIterable<string> | Iterable<string>,
  runId: string,
): AsyncIterable<EngineEvent> {
  let sequence = 0;
  const emit = (payload: EngineEvent["payload"], anchor: string): EngineEvent => ({
    runId,
    eventId: `opencode:${anchor}:${++sequence}`,
    sequence,
    payload,
  });
  // Line-buffer across chunks (#14179): a JSON record split at a chunk
  // boundary must parse whole, never drop. The trailing partial line is
  // flushed once the stream ends.
  let buffered = "";
  const handleLine = function* (line: string): Generator<EngineEvent> {
    if (!line.trim()) return;
    let parsed: unknown;
    try { parsed = JSON.parse(line); } catch { return; }
    // null / non-object JSON lines are typed skips, never a throw (#14179).
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) return;
    const record = parsed as { type?: unknown; part?: OpencodePartLike };
    const part = record.part ?? {};
      const anchor = typeof part.id === "string" && part.id ? part.id : String(record.type ?? "event");
      if (record.type === "text" && typeof part.text === "string") {
        yield emit({ type: "text", text: part.text }, anchor);
      } else if (record.type === "step_start" || record.type === "step-start") {
        yield emit({ type: "progress", message: "step_start" }, anchor);
      } else if (record.type === "step_finish" || record.type === "step-finish") {
        const input = typeof part.tokens?.input === "number" ? part.tokens.input : 0;
        const output = typeof part.tokens?.output === "number" ? part.tokens.output : 0;
        yield emit({
          type: "usage",
          usage: {
            native: [
              { unit: "input_tokens", value: input },
              { unit: "output_tokens", value: output },
            ],
            cost: typeof part.cost === "number"
              ? { provenance: "reported", amount: part.cost, currency: "USD" }
              : { provenance: "unavailable" },
          },
        }, anchor);
      } else if (record.type === "error") {
        yield emit({ type: "error", code: "opencode_provider_error", retryable: false }, anchor);
      }
    // step_start-adjacent/retry/unknown records: no neutral event (retry
    // detail stays in the drained stderr, never forwarded).
  };
  for await (const raw of lines) {
    buffered += raw;
    let newline = buffered.indexOf("\n");
    while (newline >= 0) {
      const line = buffered.slice(0, newline);
      buffered = buffered.slice(newline + 1);
      yield* handleLine(line);
      newline = buffered.indexOf("\n");
    }
  }
  if (buffered.trim()) yield* handleLine(buffered);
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
  route: OpencodeRoute;
  tenantBase: () => string;
  tenantKey: string;
  dataClass: "synthetic" | "customer";
  onRouteDecision?: (event: OpencodeRouteDecisionEvent) => void;
  /** Builds the launcher for one spawn; tests inject a fake binary process. */
  launcherFor: (args: readonly string[], env: Record<string, string>, roots: OpencodeTenantRoots) => OpencodeLauncher;
  rootsFor?: (base: string, tenantKey: string) => OpencodeTenantRoots;
}

/**
 * Subprocess transport: one `opencode run --standalone --format json`
 * invocation per turn, under per-tenant HOME/XDG roots, FR7 route-decision
 * emitted pre-spawn. Continue resumes via `--session <nativeId>`.
 */
export function createOpencodeRunTransport(options: OpencodeRunTransportOptions): OpencodeCodeAdapterTransport {
  const rootsFor = options.rootsFor ?? createOpencodeTenantRoots;
  const active = new Map<string, OpencodeRunProcess>();
  const lastSessionByRun = new Map<string, string>();

  const routeDecision = (
    context: EngineRunContext,
    lease: OpencodeCredentialLease,
    enabled: boolean,
    reason?: OpencodeRouteDenyReason,
  ) => options.onRouteDecision?.(buildOpencodeRouteDecisionEvent({
    route: options.route,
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
    if (
      normalizeOpencodeProviderId(lease.providerId) !== normalizeOpencodeProviderId(options.route.providerId) ||
      lease.credentialSource !== options.route.billingModel
    ) {
      denySpawn("lease_mismatch", opencodeError("OpenCode lease does not match the route provider/billing", "opencode_lease_mismatch"));
    }
    if (
      options.route.credentialShape === "env" &&
      !OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS.has(normalizeOpencodeProviderId(options.route.providerId))
    ) {
      denySpawn("credential_shape_env", opencodeError("OpenCode env-shape credential delivery is not gauntlet-approved for this provider", "opencode_credential_shape_env"));
    }
    if (options.route.credentialShape === "proxy") {
      if (!options.route.proxyBaseUrl) {
        denySpawn("credential_shape_env", opencodeError("OpenCode proxy route has no proxyBaseUrl configured", "opencode_proxy_unconfigured"));
      }
      try {
        assertOpencodeEndpoint(options.route.proxyBaseUrl!, options.route.egressHosts);
      } catch (error) {
        denySpawn("credential_shape_env", error instanceof Error ? error : opencodeError("opencode egress denied", "opencode_egress_denied"));
      }
    }
    routeDecision(context, lease, true);
    const roots = rootsFor(options.tenantBase(), options.tenantKey);
    const args = buildOpencodeRunArgs({
      model: options.route.modelId, message: input.text, sessionId,
    });
    const env = buildOpencodeEnvironment(lease, options.route, roots);
    const launcher = options.launcherFor(args, env, roots);
    const proc = launcher.spawnRun();
    active.set(context.runId, proc);
    let exited = false;
    proc.onExit((result) => {
      exited = true;
      active.delete(context.runId);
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
      // Kill + await the live run before deleting (#14178): a running
      // opencode holding the session DB open could resurrect transcripts
      // (WAL rewrite) after a "confirmed" erase.
      const proc = active.get(context.runId);
      if (proc) {
        proc.kill();
        await proc.whenExit();
        active.delete(context.runId);
      }
      eraseOpencodeTenantRoots(rootsFor(options.tenantBase(), options.tenantKey));
      return "confirmed";
    },
    dispose: async () => {
      for (const proc of active.values()) proc.kill();
      active.clear();
    },
  };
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
  return {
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
}

export type OpencodeCodeAdapter = EngineAdapter;
