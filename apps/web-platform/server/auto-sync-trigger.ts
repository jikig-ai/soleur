import * as Sentry from "@sentry/nextjs";
import { createServiceClient } from "@/lib/supabase/server";
import { resolveCurrentWorkspaceId } from "@/server/workspace-resolver";
import { userHasEffectiveByokKey as defaultUserHasEffectiveByokKey } from "@/server/byok-resolver";
import { RuntimeAuthError } from "@/lib/supabase/tenant";
import { AgentSessionsPausedError, assertShimEnforced } from "@/server/agent-shim-enforcement";
import { requireModelRelay } from "@/server/model-relay";
import { reportSilentFallback, warnSilentFallback } from "@/server/observability";
import * as quietWindow from "@/server/quiet-window";
import { AgentEnginePersistenceRepository, type PersistenceClient } from "@/server/agent-engine-persistence";
import { assertLegacyEngineBinding } from "@/server/agent-engine-route-guard";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import logger from "@/server/logger";

/**
 * Fire-and-forget headless sync trigger, extracted from
 * `/api/repo/setup` (route.ts:222-281) so the lease/auth resilience is
 * unit-testable without the agent SDK.
 *
 * FIX 3 (BUG 3): the post-clone sync fires immediately after the clone
 * resolves, racing the BYOK lease / tenant-JWT mint. Both `RuntimeAuthError`
 * (tenant.ts) and `ByokLeaseError("escape")` (byok-lease.ts) carry the same
 * user-facing copy ("Authentication unavailable; retry shortly") and are raised
 * at lease-bind time BEFORE any agent work — so retrying `startAgentSession`
 * with the SAME pre-created conversation is idempotent. We bound-retry ONLY
 * those classes; on exhaustion we mirror to Sentry and RETURN (never rethrow
 * into the setup `.then()`, never touch `repo_status` — the clone succeeded,
 * only the convenience auto-sync is degraded). `getUserApiKey` (agent-runner)
 * stays the authoritative chat-time backstop.
 *
 * Architecture P0-3: the `conversations` INSERT happens ONCE, OUTSIDE the retry
 * boundary (single `crypto.randomUUID()` id + `session_id`); only
 * `startAgentSession` is retried, reusing the SAME conversationId every attempt.
 * Re-INSERTing per attempt would mint orphan "active" conversations behind the
 * ready screen — the exact orphan the `userHasEffectiveByokKey` gate prevents.
 *
 * Observability note (AC10): the `op auto-sync-degraded` slug (GH013
 * committed-locally-but-could-not-push) is intentionally NOT emitted here.
 * `startAgentSession` is `Promise<void>` (fire-and-forget) — its result surfaces
 * only via `conversations.status` + the WS stream, never a return value. A
 * read-back marker is descoped for this slice, so per AC10 (no emit-less op
 * slug) GH013-degraded is observed via the existing `conversations.status =
 * "failed"` + chat-failure alert path, NOT a dedicated `auto-sync-degraded` op.
 */

/** `startAgentSession` from `@/server/agent-runner`, narrowed to the args used. */
export type StartAgentSessionFn = (
  userId: string,
  conversationId: string,
  arg3: undefined,
  arg4: undefined,
  prompt: string,
  arg6: undefined,
  arg7: undefined,
  skipSessionEnded: boolean,
  nonInteractive: boolean,
) => Promise<void>;

export interface TriggerHeadlessSyncSeams {
  /** Injected so the resilience is testable without the agent SDK. */
  startAgentSession: StartAgentSessionFn;
  /** Service-role Supabase client (conversation INSERT). */
  serviceClient?: ReturnType<typeof createServiceClient>;
  /** Resolve the active workspace_id (solo fallback = userId). */
  resolveWorkspaceId?: (
    userId: string,
    serviceClient: ReturnType<typeof createServiceClient>,
  ) => Promise<string>;
  /** Presence-gate: skip sync entirely for keyless users (#4642). */
  userHasEffectiveByokKey?: (
    userId: string,
    opts: { onErrorReturn: boolean },
  ) => Promise<boolean>;
  /** #8211 / Vehicle #3 quiet-window: true while the kill-switch refuses NEW agent
   *  sessions. Defaults to `quietWindow.newAgentSessionsRefused`. */
  newAgentSessionsRefused?: () => Promise<boolean>;
  /** Vehicle #3: optional in-flight start tracker seam (defaults to `trackSessionStart`). */
  trackSessionStart?: () => () => void;
}

/** What `triggerHeadlessSync` did. "skipped-*" are NOT successes. */
export type TriggerHeadlessSyncOutcome =
  | "started"
  | "skipped-keyless"
  | "skipped-quiet-window"
  | "skipped-sessions-paused"
  | "failed";

const HEADLESS_SYNC_PROMPT = "/soleur:sync --headless";

// Bounded retry: 1 initial attempt + MAX_RETRIES backed-off retries.
const MAX_RETRIES = 3;
// Exponential backoff (lease/JWT-mint blip is short): 1s / 3s / 9s.
const BACKOFF_MS = [1_000, 3_000, 9_000];

const LEASE_RETRY_MESSAGE = "Authentication unavailable; retry shortly";

/**
 * True when the error is a transient lease/auth-unavailable class worth
 * retrying. Matches the two typed classes plus the shared user-facing message
 * as a defensive substring (a future wrapper that loses the type but keeps the
 * copy still retries).
 */
function isLeaseRetryable(err: unknown): boolean {
  if (err instanceof RuntimeAuthError) return true;
  // #11591/#11599: an unresolved auth mode is classified by the lease itself. `auth_mode_unavailable` (a read that
  // failed for an infrastructure reason) is retried; `auth_mode_unresolved` (no binding, junk value, no resolver,
  // workspace mismatch, and any reason added later) fails the same way on every attempt, so retrying only delays the
  // failure and multiplies Sentry events. Any other lease refusal carrying a closed `reason` is deterministic too.
  // Duck-typed (name + cause) for the same import-graph reason as below.
  if (err instanceof Error && (err as { name?: unknown }).name === "ByokLeaseError") {
    const { cause, reason } = err as { cause?: unknown; reason?: unknown };
    if (cause === "auth_mode_unavailable") return true;
    if (cause === "auth_mode_unresolved" || reason !== undefined) return false;
  }
  // Duck-type `ByokLeaseError("escape")` by name + cause instead of importing
  // the heavy `byok-lease` module graph (its module-init `createChildLogger` +
  // tenant client) into the `/api/repo/setup` route's STATIC import graph. The
  // constructor pins `this.name = "ByokLeaseError"` (byok-lease.ts:175), so the
  // structural check is exact for the typed instance.
  if (
    err instanceof Error &&
    (err as { name?: unknown }).name === "ByokLeaseError" &&
    (err as { cause?: unknown }).cause === "escape"
  ) {
    return true;
  }
  if (err instanceof Error && err.message.includes(LEASE_RETRY_MESSAGE)) {
    return true;
  }
  return false;
}

function delay(ms: number): Promise<void> {
  return new Promise((res) => setTimeout(res, ms));
}

export async function triggerHeadlessSync(
  userId: string,
  repoUrl: string,
  seams: TriggerHeadlessSyncSeams,
): Promise<TriggerHeadlessSyncOutcome> {
  // Vehicle #3 (Ref #14081, CTO Fork T5): register in-flight start strictly BEFORE
  // the quiet-window gate and release deterministically in `finally`.
  const releaseStart = (seams.trackSessionStart ?? quietWindow.trackSessionStart)();
  try {
    // #8211 / Vehicle #3 quiet-window (CTO ruling: fail-closed, refuse, do not exempt).
    // FIRST statement inside tracked window: no BYOK read, no conversation row, no
    // repo_status change. Emits WARN (`level >= 40`) with hashed user id only.
    const refused =
      seams.newAgentSessionsRefused ??
      (() => quietWindow.newAgentSessionsRefused());
    // Fail CLOSED: a throwing flag read must never admit a background agent
    // session during freeze, and must never rethrow into `/api/repo/setup`.
    let isRefused = false;
    try {
      isRefused = await refused();
    } catch (err) {
      warnSilentFallback(err, {
        feature: "quiet-window",
        op: "auto-sync-gate-error",
        message: "quiet-window gate failed in auto-sync; refusing auto-sync (fail-closed)",
      });
      logger.warn(
        {
          feature: "quiet-window",
          op: "auto-sync-gate-error",
          userIdHash: hashUserIdValue(userId),
        },
        "quiet-window: gate error; skipped the auto-sync (fail-closed)",
      );
      return "skipped-quiet-window";
    }
    if (isRefused) {
      logger.warn(
        {
          feature: "quiet-window",
          op: "auto-sync-skipped",
          userIdHash: hashUserIdValue(userId),
        },
        "quiet-window: skipped the auto-sync (new-sessions-paused)",
      );
      return "skipped-quiet-window";
    }

    // Same place, for the shim gate and the model relay: `startAgentSession` answers that refusal itself and resolves, which would
    // read here as "started" and leave a failed conversation behind a page that says the analysis is running. The gate sends the alert.
    try {
      assertShimEnforced();
      requireModelRelay();
    } catch (err) {
      if (!(err instanceof AgentSessionsPausedError)) {
        // Never rethrow: the setup route would record the finished clone as failed.
        reportSilentFallback(err, { feature: "repo-setup", op: "auto-sync-shim-gate", extra: { userId } });
        return "failed";
      }
      logger.warn(
        { feature: "repo-setup", op: "agent-sessions-paused-gate", check: err.fault, userIdHash: hashUserIdValue(userId) },
        "agent sessions paused: skipped the auto-sync",
      );
      return "skipped-sessions-paused";
    }

    const serviceClient = seams.serviceClient ?? createServiceClient();
    const resolveWorkspaceId = seams.resolveWorkspaceId ?? resolveCurrentWorkspaceId;
    const userHasEffectiveByokKey =
      seams.userHasEffectiveByokKey ?? defaultUserHasEffectiveByokKey;

    // Presence-gate: skip entirely for users without a usable key (#4642). The
    // sync agent rejects at getUserApiKey enforcement otherwise, leaving an
    // orphaned "active" conversation behind a "ready" screen. Fail-open
    // (onErrorReturn:true) so keyed/delegated users are never blocked —
    // getUserApiKey stays the authoritative backstop.
    const hasEffectiveKey = await userHasEffectiveByokKey(userId, {
      onErrorReturn: true,
    });
    if (!hasEffectiveKey) return "skipped-keyless";

    // --- Conversation INSERT: ONCE, OUTSIDE the retry boundary (P0-3) ---
    const conversationId = crypto.randomUUID();
    // conversations.workspace_id is NOT NULL (migration 059); resolve the active
    // workspace (solo fallback = userId) or the INSERT 23502s and the sync
    // conversation is never created.
    const conversationWorkspaceId = await resolveWorkspaceId(userId, serviceClient);
    const { error: convError } = await serviceClient.from("conversations").insert({
      id: conversationId,
      user_id: userId,
      workspace_id: conversationWorkspaceId,
      repo_url: repoUrl,
      domain_leader: "system",
      status: "active",
      session_id: crypto.randomUUID(),
    });

    if (convError) {
      Sentry.withIsolationScope(() => {
        Sentry.getCurrentScope().setUser({ id: hashUserIdValue(userId) });
        reportSilentFallback(convError, {
          feature: "repo-setup",
          op: "auto-sync-trigger",
          message: "Failed to create sync conversation",
          extra: { userId, repoUrl },
        });
      });
      return "failed";
    }

    // Bind the engine run before dispatch (#11591). The credential lease reads the binding's auth mode and
    // fails closed for an owner holding a subscription row when the conversation is unbound; a fresh insert
    // has no concurrent binder, so a plain bind is enough. A failed bind is non-fatal (Sentry-mirrored): the
    // lease still fails closed for a subscription holder and every other user is unaffected. A SUCCESSFUL
    // bind to a non-Claude engine stops the dispatch (as ws-handler does): this headless sync always runs Claude.
    let binding: unknown;
    try {
      binding = await new AgentEnginePersistenceRepository(serviceClient as unknown as PersistenceClient).bind({
        workspaceId: conversationWorkspaceId,
        executionKind: "conversation",
        conversationId,
        createdBy: userId,
      });
    } catch (bindErr) {
      reportSilentFallback(bindErr, {
        feature: "repo-setup",
        op: "auto-sync-bind",
        message: "Failed to bind the sync conversation's engine run",
      });
    }
    if (binding !== undefined) {
      try {
        assertLegacyEngineBinding(binding);
      } catch (mismatch) {
        reportSilentFallback(mismatch, {
          feature: "repo-setup",
          op: "auto-sync-bind-engine",
          message: "Sync conversation bound to an engine the headless sync cannot run",
        });
        return "failed";
      }
    }

    // --- Retry wraps ONLY startAgentSession, reusing the SAME conversationId ---
    let lastErr: unknown;
    for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
      try {
        await seams.startAgentSession(
          userId,
          conversationId,
          undefined,
          undefined,
          HEADLESS_SYNC_PROMPT,
          undefined,
          undefined,
          false,
          // #11303 — nobody is present to answer a review card in background sync: gated platform tools are denied at once.
          true,
        );
        return "started"; // success
      } catch (err) {
        lastErr = err;
        // Only the lease/auth-unavailable classes are retried; everything else
        // (and the final exhausted attempt) falls loud below.
        if (attempt < MAX_RETRIES && isLeaseRetryable(err)) {
          logger.warn(
            { userId, attempt: attempt + 1 },
            "Auto-sync lease/auth unavailable — backing off before retry",
          );
          await delay(BACKOFF_MS[attempt] ?? BACKOFF_MS[BACKOFF_MS.length - 1]);
          continue;
        }
        break;
      }
    }

    // Exhausted (or non-retryable): mirror to Sentry, never rethrow, never touch
    // repo_status (stays "ready" — the clone succeeded; only auto-sync degraded).
    Sentry.withIsolationScope(() => {
      Sentry.getCurrentScope().setUser({ id: hashUserIdValue(userId) });
      reportSilentFallback(lastErr, {
        feature: "repo-setup",
        op: "auto-sync-trigger",
        message: "Auto-triggered sync failed (lease/auth unavailable after retries)",
        extra: { userId, repoUrl },
      });
    });
    return "failed";
  } finally {
    releaseStart();
  }
}
