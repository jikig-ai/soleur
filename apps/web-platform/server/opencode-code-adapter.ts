import type {
  EngineAdapter,
  EngineEvent,
  EngineInput,
  EngineRunContext,
  EngineRunStatus,
  NativeSessionReference,
} from "./agent-engine-contract";
import type { OpencodeCredentialSource, OpencodeRoute, OpencodeRouteDecisionEvent } from "./opencode-route-config";
import { buildOpencodeRouteDecisionEvent } from "./opencode-route-config";
import {
  buildOpencodeEnvironment,
  buildOpencodeRunArgs,
  createOpencodeTenantRoots,
  eraseOpencodeTenantRoots,
  type OpencodeLauncher,
  type OpencodeTenantRoots,
} from "./opencode-launcher";

export const OPENCODE_ENGINE_ID = "opencode" as const;
export type OpencodeAuthMode = "byok" | "model1";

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
  return Object.assign(new Error("OpenCode provider request failed"), { code });
}

export function validateOpencodeEvent(event: EngineEvent, expectedRunId: string): EngineEvent {
  if (event.runId !== expectedRunId || !event.eventId || !Number.isInteger(event.sequence) || event.sequence < 1) {
    throw Object.assign(new Error("OpenCode event does not match the bound run"), { code: "opencode_event_invalid" });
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
    return Object.assign(new Error("OpenCode credentials are revoked"), { code: "opencode_credentials_revoked" });
  }
  return error instanceof Error ? error : new Error("OpenCode authentication failed");
}

function validateLease(lease: OpencodeCredentialLease): OpencodeCredentialLease {
  if (!Number.isFinite(lease.expiresAt) || lease.expiresAt <= Date.now()) {
    throw Object.assign(new Error("OpenCode credential lease expired"), { code: "opencode_credential_expired" });
  }
  if (!lease.accessToken.trim()) {
    throw Object.assign(new Error("OpenCode credential lease is empty"), { code: "opencode_credential_invalid" });
  }
  return lease;
}

/** Mode-stable credential seam (codex auth boundary mirror). */
export function createOpencodeAuthBoundary(provider: OpencodeAuthProvider): OpencodeAuthBoundary {
  const mode = provider.mode;
  let loggedOut = false;
  const assertStableMode = () => {
    if (provider.mode !== mode) {
      throw Object.assign(new Error("OpenCode auth mode changed during a session"), {
        code: "opencode_auth_mode_changed",
      });
    }
  };
  const assertActive = () => {
    if (loggedOut) {
      throw Object.assign(new Error("OpenCode credentials have been logged out"), { code: "opencode_credentials_logged_out" });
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
  for await (const raw of lines) {
    for (const line of raw.split("\n")) {
      if (!line.trim()) continue;
      let record: { type?: unknown; part?: OpencodePartLike };
      try { record = JSON.parse(line) as typeof record; } catch { continue; }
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
    }
  }
}

export interface OpencodeCodeAdapterTransport {
  start(context: EngineRunContext, input: EngineInput, lease: OpencodeCredentialLease): AsyncIterable<EngineEvent>;
  continue(context: EngineRunContext, session: NativeSessionReference, input: EngineInput, lease: OpencodeCredentialLease): AsyncIterable<EngineEvent>;
  cancel(context: EngineRunContext, session: NativeSessionReference, lease: OpencodeCredentialLease): Promise<"requested" | "confirmed">;
  reconcile(context: EngineRunContext, session: NativeSessionReference, lease: OpencodeCredentialLease): Promise<EngineRunStatus>;
  resumeFromCursor(context: EngineRunContext, cursor: string | null, lease: OpencodeCredentialLease): AsyncIterable<EngineEvent>;
  respondToApproval(context: EngineRunContext, requestId: string, decision: "allow" | "deny", lease: OpencodeCredentialLease): Promise<void>;
  erase(context: EngineRunContext, session: NativeSessionReference, lease: OpencodeCredentialLease): Promise<"confirmed" | "unsupported">;
  dispose(): Promise<void>;
}

export interface OpencodeRunTransportOptions {
  route: OpencodeRoute;
  tenantBase: () => string;
  tenantKey: string;
  cwd?: string;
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
  const active = new Map<string, { kill: () => void }>();
  const lastSessionByRun = new Map<string, string>();

  async function* spawn(
    context: EngineRunContext,
    input: EngineInput,
    lease: OpencodeCredentialLease,
    sessionId?: string,
  ): AsyncIterable<EngineEvent> {
    options.onRouteDecision?.(buildOpencodeRouteDecisionEvent({
      route: options.route,
      dataClass: options.dataClass,
      credentialSource: lease.credentialSource,
      enabled: true,
    }));
    const roots = rootsFor(options.tenantBase(), options.tenantKey);
    const args = buildOpencodeRunArgs({
      model: options.route.modelId, message: input.text, sessionId,
    });
    const env = buildOpencodeEnvironment(lease, options.route, roots);
    const launcher = options.launcherFor(args, env, roots);
    const proc = launcher.spawnRun();
    active.set(context.runId, proc);
    proc.onExit((code) => {
      active.delete(context.runId);
      if (code === 0) lastSessionByRun.delete(context.runId);
    });
    yield* translateOpencodeRunStream(proc.stdout, context.runId);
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
      throw Object.assign(new Error("OpenCode approvals are unsupported in v1; never auto-granted"), {
        code: "opencode_approval_unsupported",
      });
    },
    erase: async () => {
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
    try { lease = await auth.acquire(); } catch (error) { throw sanitizeOpencodeError(error); }
    let refreshed = false;
    let lastSequence = 0;
    while (true) {
      try {
        for await (const event of await load(lease)) {
          const validated = validateOpencodeEvent(event, runId);
          if (validated.sequence <= lastSequence) {
            throw Object.assign(new Error("OpenCode event sequence is stale or duplicated"), {
              code: "opencode_event_sequence_invalid",
            });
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
    erase: async (context, session) => call((lease) => transport.erase(context, session, lease)),
    dispose: () => transport.dispose(),
  };
}

export type OpencodeCodeAdapter = EngineAdapter;
