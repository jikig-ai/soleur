/**
 * Process-local registry of in-flight agent sessions.
 *
 * Extracted from `agent-runner.ts` for unit-testability of `abortSession`
 * (feat-abort-conversation-web PR1, plan §1.9). Lifting the Map +
 * abort helpers into a dependency-free module lets the abort tests
 * exercise broadcast/leader-keyed/cross-user/idempotency invariants
 * without spinning up the SDK + Supabase + observability surfaces that
 * `agent-runner.ts` pulls in at module-init time.
 *
 * Key shape:
 *   - `userId:conversationId` for single-leader (un-routed) sessions.
 *   - `userId:conversationId:leaderId` for multi-leader dispatch
 *     (`agent-runner.ts dispatchToLeaders`). Each leader runs its own
 *     `startAgentSession` closure and registers under its own key.
 *
 * Broadcast: an un-keyed `abortSession(userId, conversationId)` aborts
 * EVERY leader's session for the conversation by prefix-matching
 * `${userId}:${conversationId}` and `${userId}:${conversationId}:`.
 * This is load-bearing for the user-initiated Stop semantics — the
 * web-platform UX is "stop my conversation"; per-leader Stop is an
 * orchestration detail the user never sees (plan "Alternative Approaches
 * Considered"). Without broadcast, multi-leader turns could leave a
 * hidden leader session burning the user's BYOK key after Stop (G3).
 *
 * Process-local: see #2955 for the durable-state ADR; restart still
 * loses in-flight session bindings.
 */

import type { AgentSession } from "./review-gate";
import { SessionAbortError, type AbortKind } from "./abort-classifier";
import { reportSilentFallback } from "./observability";
import { endApprovedPushRuns, type ApprovedPushEndedBy } from "./approved-push-runs";
import { leaderTreeSessions } from "./workspace-tree-sessions";

// Anchor process-local maps on globalThis via Symbol.for so the custom server
// bundle (`dist/server/index.cjs`) and Next.js App Router bundle (`.next/server/**`)
// share one live session registry inside the same Node.js process (Vehicle #3,
// Ref #14081 — mirrors `workspace-reap-guard.ts`).
const AGENT_SESSION_REGISTRY_KEY = Symbol.for("soleur.agentSessionRegistryState");
interface AgentSessionRegistryState {
  activeSessions: Map<string, AgentSession>;
  userWorkspaces: Map<string, string>;
  activeTurnConversations: Map<string, string>;
}
const registryGlobals = globalThis as typeof globalThis & {
  [AGENT_SESSION_REGISTRY_KEY]?: AgentSessionRegistryState;
};
const registryState = (registryGlobals[AGENT_SESSION_REGISTRY_KEY] ??= {
  activeSessions: new Map<string, AgentSession>(),
  userWorkspaces: new Map<string, string>(),
  activeTurnConversations: new Map<string, string>(),
});

const activeSessions = registryState.activeSessions;

// Sidecar map for workspace association (feat-team-workspace-multi-user
// Phase 5.5 / Kieran C5). Keyed by userId (not sessionKey) because a single
// WS connection's current_organization_id is invariant for the connection
// lifetime — Phase 5.4's `supabase.auth.refreshSession()` on org-switch
// produces a fresh JWT which, in practice, drives a reconnect rather than
// repurposing the open socket. Multi-tab races covered by AC-FLOW3.
//
// abortAllWorkspaceMemberSessions matches `userId AND workspaceId` so that
// removing Harry from jikigai does NOT abort his sessions in his personal
// workspace (Kieran C5 correction).
const userWorkspaces = registryState.userWorkspaces;

// feat-stream-since-disconnect (#5273) — sidecar `userId → conversationId`
// binding for the user's currently-streaming turn. The streaming WS frames
// (`stream`/`tool_use`/`tool_progress`/…) carry NO `conversationId` on the
// wire, and `sessions` (in ws-handler) is DELETED on socket close — so during
// the disconnect grace window the replay write-hook has no other way to key a
// frame to its conversation. This binding survives socket close (it lives in
// this registry, not in `sessions`) and is reclaimed at turn teardown
// (`unregisterSession`). Keyed by userId; multi-leader dispatch shares one
// conversationId so the binding is unambiguous. See ADR-059.
const activeTurnConversations = registryState.activeTurnConversations;

/** Compose the registry key for a session. Multi-leader dispatch uses
 *  the 3-segment form so per-leader cancellation is possible without
 *  killing sibling leaders. */
export function sessionKey(
  userId: string,
  conversationId: string,
  leaderId?: string,
): string {
  return leaderId
    ? `${userId}:${conversationId}:${leaderId}`
    : `${userId}:${conversationId}`;
}

/** Register a session in the process-local map. Overwrites any existing
 *  entry under the same key — the caller is expected to abort the
 *  prior session first (see `startAgentSession` in `agent-runner.ts`,
 *  which checks `activeSessions.get(key)` before set). */
export function registerSession(
  userId: string,
  conversationId: string,
  session: AgentSession,
  leaderId?: string,
): void {
  activeSessions.set(sessionKey(userId, conversationId, leaderId), session);
  // feat-stream-since-disconnect (#5273) — bind the user's active streaming
  // conversation so the replay write-hook can key gap-emitted frames that
  // lack a wire `conversationId`.
  activeTurnConversations.set(userId, conversationId);
}

/** Remove a session from the registry. Called from the finally block of
 *  `startAgentSession` so a completed/errored/aborted turn doesn't leave
 *  a stale entry that blocks the next session start. */
export function unregisterSession(
  userId: string,
  conversationId: string,
  leaderId?: string,
): void {
  activeSessions.delete(sessionKey(userId, conversationId, leaderId));
  // feat-stream-since-disconnect (#5273) — recompute the user's active-turn
  // binding. If another session for this user remains (a sibling leader still
  // streaming), repoint at its conversation; otherwise drop the binding so a
  // post-turn frame can never mis-key into a stale conversation's buffer.
  const userPrefix = `${userId}:`;
  let remaining: string | undefined;
  for (const key of activeSessions.keys()) {
    if (key.startsWith(userPrefix)) {
      remaining = key.slice(userPrefix.length).split(":")[0];
      break;
    }
  }
  if (remaining) {
    activeTurnConversations.set(userId, remaining);
  } else {
    activeTurnConversations.delete(userId);
  }
}

/** feat-stream-since-disconnect (#5273) — the conversationId of the user's
 *  currently-streaming turn, or undefined when no turn is active. Used by the
 *  replay write-hook to key frames that lack a wire `conversationId`, including
 *  during the disconnect grace window (this binding survives socket close). */
export function getActiveTurnConversation(userId: string): string | undefined {
  return activeTurnConversations.get(userId);
}

/** feat-stream-since-disconnect (#5273) — bind the user's active-turn
 *  conversation for paths that do NOT register an `AgentSession` in this
 *  registry (the cc-soleur-go runner emits frames via `sendToClient` without
 *  going through `registerSession`). Without this, gap-emitted cc frames key
 *  to `undefined` and are silently dropped — the feature's core scenario
 *  fails for the dominant conversation path. Paired with
 *  `clearActiveTurnConversation` at the cc turn boundary. */
export function setActiveTurnConversation(
  userId: string,
  conversationId: string,
): void {
  if (!conversationId) return;
  activeTurnConversations.set(userId, conversationId);
}

/** feat-stream-since-disconnect (#5273) — drop the cc active-turn binding at
 *  turn end. Only clears when the binding still points at `conversationId`, so
 *  a newer turn that already repointed the binding is not clobbered. */
export function clearActiveTurnConversation(
  userId: string,
  conversationId: string,
): void {
  if (activeTurnConversations.get(userId) === conversationId) {
    activeTurnConversations.delete(userId);
  }
}

/** #8211 quiet-window read — the number of in-flight legacy-leader sessions on
 *  this host. A bare count: never the keys (they embed user and conversation
 *  ids). The cc-soleur-go lineage is counted separately (cc-dispatcher). */
export function activeLegacySessionCount(): number {
  return activeSessions.size;
}

/** Look up a single session by exact key. */
export function getSession(
  userId: string,
  conversationId: string,
  leaderId?: string,
): AgentSession | undefined {
  return activeSessions.get(sessionKey(userId, conversationId, leaderId));
}

/** Iterate every entry whose key matches the conversation prefix. Callers
 *  use this to find a review-gate resolver across leader keys. */
export function forEachSessionForConversation(
  userId: string,
  conversationId: string,
  fn: (key: string, session: AgentSession) => boolean | void,
): void {
  const prefix = `${userId}:${conversationId}`;
  for (const [key, session] of activeSessions) {
    if (key === prefix || key.startsWith(`${prefix}:`)) {
      const stop = fn(key, session);
      if (stop === true) return;
    }
  }
}

/** True while a session of the conversation runs that nothing has aborted yet. An aborted one is on its way out. */
export function hasRunningSessionForConversation(userId: string, conversationId: string): boolean {
  let running = false;
  forEachSessionForConversation(userId, conversationId, (_key, session) => (running ||= !session.abort.signal.aborted));
  return running;
}

// ---------------------------------------------------------------------------
// Cross-lineage live-loop predicate (#9270 review P1)
// ---------------------------------------------------------------------------
//
// `activeSessions` is the LEGACY lineage only — the cc/soleur-go lineage
// holds its live `Query` objects in `SoleurGoRunner.activeQueries`, owned by
// cc-dispatcher's module-scope `_runner` singleton. A predicate that checks
// only `activeSessions` structurally cannot see a live cc turn.
//
// The stuck-active reaper's `find_stuck_active_conversations` RPC matches
// `status='active'` rows whose slot row is MISSING (`s.id IS NULL`) or whose
// heartbeat is stale — a candidate set computed in SQL, blind to in-process
// liveness. Resume/follow-up turns never re-acquire a slot
// (`acquireSlot` runs on `start_session` only; `touchSlot` is UPDATE-only),
// so a resumed conversation's live turn is slotless BY DESIGN and the
// `s.id IS NULL` arm would reap it mid-run. This shared predicate is the
// no-false-reap discriminator: "no heartbeat" is only reaping evidence when
// no in-process loop owns the row either.
const liveLoopProbes = new Set<(conversationId: string) => boolean>();

/** Register an additional lineage probe (idempotent — Set-deduped).
 *  cc-dispatcher calls this at module load with `hasActiveCcQuery`; a probe
 *  is a pure read (`false` when its runner does not exist yet), so
 *  registration order vs. runner creation is irrelevant. */
export function registerLiveLoopProbe(
  probe: (conversationId: string) => boolean,
): void {
  liveLoopProbes.add(probe);
}

/** True when ANY in-process agent loop owns the conversation — legacy
 *  `activeSessions` entries plus every registered external probe (cc).
 *  Consumers: the stuck-active reaper's candidate filter and ws-handler's
 *  dead-socket reap — both must never tear down a running turn. */
export function hasLiveAgentLoop(
  userId: string,
  conversationId: string,
): boolean {
  let found = false;
  forEachSessionForConversation(userId, conversationId, () => {
    found = true;
    return true;
  });
  if (found) return true;
  for (const probe of liveLoopProbes) {
    if (probe(conversationId)) return true;
  }
  return false;
}

/**
 * Abort a running agent session.
 *
 * - When `leaderId` is provided, only that leader's session is aborted.
 * - When omitted, ALL sessions for `(userId, conversationId)` are aborted
 *   via prefix match — the load-bearing path for user-initiated Stop in
 *   multi-leader dispatch (plan §"Reconciliation" row 1).
 *
 * The Error message embeds `reason` so `agent-runner.ts`'s for-await
 * abort branch can read `controller.signal.reason` and route the
 * persistence + status-update logic via `classifyAbortReason` in
 * `abort-classifier.ts`.
 *
 * Returns the number of REGISTERED `activeSessions` entries matched and
 * signalled on THIS host. Two scoping caveats are load-bearing for any future
 * consumer (notably the Phase-3 coordinator-forward decision, ADR-068 §4):
 *   - LEGACY LINEAGE ONLY. This counts only the `sendUserMessage` /
 *     `activeSessions` lineage. A live cc-soleur-go turn (the dominant path,
 *     #3270) lives in the cc registry (`activeQueries`, aborted via
 *     `closeCcConversation`) and is NEVER registered in `activeSessions`, so it
 *     returns 0 here. A complete "is this conversation live on this host?"
 *     predicate must OR this with a cc-registry found-count — do NOT route a
 *     forward decision on this count alone (the dual-lineage trap,
 *     `2026-06-14-ws-lifecycle-hook-must-cover-both-legacy-and-cc-soleur-go-turn-boundaries.md`;
 *     `runDisconnectGraceAbort` itself signals BOTH surfaces for this reason).
 *   - REGISTERED, not live: a finishing-but-not-yet-`unregisterSession`'d entry
 *     still counts (over-count ⇒ suppress an unneeded forward — the safe
 *     direction), and a just-starting turn before `registerSession` returns 0.
 * Harmless at `replicas = 1` (no consumer reads the return). The full forward
 * rationale lives in ADR-068, not here.
 */
export function abortSession(
  userId: string,
  conversationId: string,
  reason?: AbortKind,
  leaderId?: string,
): number {
  const kind: AbortKind = reason ?? "disconnected";

  if (leaderId) {
    const session = activeSessions.get(sessionKey(userId, conversationId, leaderId));
    if (session) {
      session.abort.abort(new SessionAbortError(kind));
      return 1;
    }
    return 0;
  }

  // Broadcast: abort every session for this (userId, conversationId).
  const prefix = `${userId}:${conversationId}`;
  let aborted = 0;
  for (const [key, session] of activeSessions) {
    if (key === prefix || key.startsWith(`${prefix}:`)) {
      session.abort.abort(new SessionAbortError(kind));
      aborted += 1;
    }
  }
  return aborted;
}

/** Abort every session for a user. Called during account deletion. Also ends the user's approved pushes that have not started. */
export function abortAllUserSessions(userId: string): void {
  endApprovedPushRuns({ userId }, { endedBy: "account_erased" });
  const prefix = `${userId}:`;
  for (const [key, session] of activeSessions) {
    if (key.startsWith(prefix)) {
      session.abort.abort(new SessionAbortError("account_deleted"));
    }
  }
}

/**
 * Associate a userId with a current workspaceId (Phase 5.5 / Kieran C5).
 *
 * Called from ws-handler at session-open time (after the JWT current_organization_id
 * is resolved). The association is process-local and survives reconnects (the
 * sidecar map persists across socket close until explicitly cleared via
 * `clearUserWorkspace` on the FINAL disconnect path or until the entry is
 * overwritten by a fresh association on the next connection).
 *
 * Setting to undefined / empty is a no-op. Callers MUST resolve a real
 * workspaceId before invoking. Solo users carry workspaceId === userId per
 * the N2 invariant (migration 053 §1.1.7 backfill).
 */
export function setUserWorkspace(
  userId: string,
  workspaceId: string,
): void {
  if (!workspaceId) return;
  userWorkspaces.set(userId, workspaceId);
}

/** Remove a userId → workspaceId binding. Called on WS close. */
export function clearUserWorkspace(userId: string): void {
  userWorkspaces.delete(userId);
}

/** Inspect the current workspace binding for a user. Returns undefined when
 *  unbound (pre-Phase 5.5 sessions, or post-WS-close). */
export function getUserWorkspace(userId: string): string | undefined {
  return userWorkspaces.get(userId);
}

/**
 * Durable workspace-binding resolver (AC4, #5240). Resolve the user's active
 * workspace id, preferring the hot in-memory Map and falling back to a DURABLE
 * DB read when the Map is empty (the post-restart / pre-WS-open window).
 *
 * The in-memory `userWorkspaces` Map is process-local and ephemeral: it is
 * cleared on disconnect (`clearUserWorkspace`) and only re-populated at WS-open
 * (`setUserWorkspace`). A backend process restart wipes it entirely, so any
 * consumer that runs before re-population used to abort with
 * "No workspace binding for user". This resolver eliminates those throw sites
 * by rehydrating lazily from `user_session_state.current_workspace_id` (the
 * ADR-044 source-of-truth that `resolveCurrentWorkspaceId`/
 * `resolveActiveWorkspacePath` already read).
 *
 * The DB read is INJECTED as a closure (`readDbWorkspaceId`) so this module
 * stays free of Supabase/SDK imports (see the module docblock) and unit-tests
 * can drive every branch with a bare spy. `ws-handler` passes
 * `(uid) => readWorkspaceIdFromDb(uid, tenant)`.
 *
 * Three cases, treated differently from `resolveCurrentWorkspaceId` (which
 * `?? userId` solo-falls-back — wrong here, because both consumers WRITE the
 * resolved id as a durable cross-tenant `conversations.workspace_id` /
 * slot `p_workspace_id`):
 *   1. Map hit                → return it (hot path, zero DB cost).
 *   2. Map miss + DB binding  → rehydrate-writeback via `setUserWorkspace`,
 *                               then return it (the new durable path).
 *   3. Map miss + DB absent/null OR DB read error → THROW + Sentry mirror.
 *      Never returns `userId` — a genuinely-unbound user is an honest,
 *      retryable failure (the fail-loud contract #5256 adopted), not a
 *      silent solo-fallback that could cross a tenant boundary.
 */
export async function resolveUserWorkspaceBinding(
  userId: string,
  readDbWorkspaceId: (userId: string) => Promise<string | null>,
): Promise<string> {
  const cached = userWorkspaces.get(userId);
  if (cached) return cached;

  let dbWorkspaceId: string | null;
  try {
    dbWorkspaceId = await readDbWorkspaceId(userId);
  } catch (err) {
    reportSilentFallback(err, {
      feature: "agent-session-registry",
      op: "resolveUserWorkspaceBinding.db-read",
      extra: { userId },
    });
    throw new Error(
      "Unable to resolve workspace binding for user — durable DB read failed.",
    );
  }

  if (dbWorkspaceId) {
    // Rehydrate-writeback: subsequent consumers on the same connection skip the
    // DB. setUserWorkspace no-ops on a falsy id, so the writeback is safe.
    setUserWorkspace(userId, dbWorkspaceId);
    return dbWorkspaceId;
  }

  reportSilentFallback(
    new Error("user_session_state.current_workspace_id absent or null"),
    {
      feature: "agent-session-registry",
      op: "resolveUserWorkspaceBinding.unresolvable",
      extra: { userId },
    },
  );
  throw new Error(
    "Unable to resolve workspace binding for user — no durable binding found.",
  );
}

/**
 * Abort every session for a user whose current workspace binding equals
 * `workspaceId`. Called from `workspace-membership.ts:removeWorkspaceMember`
 * after the SQL RPC completes successfully (AC-FLOW2).
 *
 * Kieran C5: using `abortAllUserSessions(userId)` would over-kill — Harry
 * being removed from jikigai must NOT abort his sessions running against
 * his personal workspace. The membership check happens inside the SQL RPC
 * (atomic with the membership delete); this function fires only the
 * client-side SIGTERM equivalent. Sessions whose workspace binding does
 * not match the target workspaceId are left untouched.
 *
 * The cost-row for the partial run writes with `status='interrupted'` via
 * the for-await abort branch in `agent-runner.ts` reading the
 * `workspace_membership_revoked` `AbortKind` (see abort-classifier.ts).
 */
export function abortAllWorkspaceMemberSessions(
  workspaceId: string,
  userId: string,
): void {
  // Before the early return: a run is matched on user AND workspace, whatever the user's connection is bound to by now (#14597).
  endApprovedPushRuns({ userId, workspaceId }, { endedBy: "member_change" });
  if (userWorkspaces.get(userId) !== workspaceId) return;
  const prefix = `${userId}:`;
  for (const [key, session] of activeSessions) {
    if (key.startsWith(prefix)) {
      session.abort.abort(new SessionAbortError("workspace_membership_revoked"));
    }
  }
}

/**
 * Abort EVERY active session bound to `workspaceId`, regardless of which member
 * owns it. Called from `repo/disconnect` (ADR-044 PR-2 / P0-6) BEFORE tearing
 * down a SHARED team workspace dir: the `rm` removes the clone for all members,
 * so any member mid-agent-turn in that dir must be aborted first or it hits
 * ENOENT mid-write.
 *
 * Distinct from `abortAllWorkspaceMemberSessions`, which is scoped to a SINGLE
 * member's own sessions (the member-removal flow must not touch other members).
 * Here the whole shared clone is disappearing, so every session bound to it must
 * stop — keyed on the per-user workspace binding (`userWorkspaces`), matching the
 * sibling function's binding semantics. Reuses the `workspace_membership_revoked`
 * abort kind (the client-observable effect — an interrupted turn — is identical).
 */
export function abortAllSessionsForWorkspace(
  workspaceId: string,
  endedBy: Extract<ApprovedPushEndedBy, "repo_disconnected" | "workspace_erased">,
): void {
  endApprovedPushRuns({ workspaceId }, { endedBy });
  for (const [key, session] of activeSessions) {
    const sessionUserId = key.split(":")[0];
    if (userWorkspaces.get(sessionUserId) === workspaceId) {
      session.abort.abort(new SessionAbortError("workspace_membership_revoked"));
    }
  }
  // #14806: the loop goes by where the user is connected now. This goes by where a session works: only those must not push or
  // save the copy that is about to go, and it also finds one whose user has switched away. After the loop, so that a session
  // which the loop reached keeps its reason.
  for (const s of leaderTreeSessions(workspaceId)) s.stop(false);
}

/** True while ANY registered session exists for `userId` (legacy lineage). */
export function hasRegisteredSessionForUser(userId: string): boolean {
  const prefix = `${userId}:`;
  for (const key of activeSessions.keys()) {
    if (key.startsWith(prefix)) return true;
  }
  return false;
}

/** True while ANY registered session is bound to `workspaceId` (any member), or a leader's session works in its copy. */
export function hasRegisteredSessionForWorkspace(workspaceId: string): boolean {
  for (const key of activeSessions.keys()) {
    if (userWorkspaces.get(key.split(":")[0]) === workspaceId) return true;
  }
  return leaderTreeSessions(workspaceId).length > 0;
}

export const SESSION_DRAIN_MAX_MS = 5_000;
export const SESSION_DRAIN_STEP_MS = 100;
/** Hard ceiling on a caller-supplied `maxMs`. */
export const SESSION_DRAIN_MAX_CEILING_MS = 30_000;

/**
 * Bounded wait for the aborted sessions of a user / workspace to deregister.
 *
 * `abortAllUserSessions` / `abortAllSessionsForWorkspace` only SIGNAL an
 * AbortController; the session's child can still be writing under the tree for
 * a moment. A rm that races it sees ENOENT/ENOTEMPTY and falls into the
 * permission-repair and move-aside phases. Callers abort first, then call this,
 * then reap. Polls `isLive` every `stepMs` up to `maxMs` and ALWAYS returns
 * (never blocks an erasure on a stuck session): `drained: false` means the
 * bound elapsed with sessions still registered, and the caller proceeds anyway
 * after logging a hashed breadcrumb.
 *
 * Scope: leader sessions only. The workspace wait also covers those that `activeSessions`
 * no longer holds (`leaderTreeSessions`). Concierge sessions are in neither (#14951; see the
 * `abortSession` note on the dual-lineage trap).
 */
export async function waitForSessionsToDeregister(
  isLive: () => boolean,
  opts: { maxMs?: number; stepMs?: number } = {},
): Promise<{ drained: boolean; waitedMs: number }> {
  // Clamp, so no caller can spin (stepMs 0 / NaN) or park an erasure for minutes (maxMs huge).
  const finite = (n: number | undefined, d: number) => (typeof n === "number" && Number.isFinite(n) ? n : d);
  const maxMs = Math.min(finite(opts.maxMs, SESSION_DRAIN_MAX_MS), SESSION_DRAIN_MAX_CEILING_MS);
  const stepMs = Math.max(finite(opts.stepMs, SESSION_DRAIN_STEP_MS), 1);
  let waitedMs = 0;
  while (isLive()) {
    if (waitedMs >= maxMs) return { drained: false, waitedMs };
    await new Promise<void>((r) => setTimeout(r, stepMs));
    waitedMs += stepMs;
  }
  return { drained: true, waitedMs };
}

/**
 * The drain step both erasure callers (account-delete, repo/disconnect) run between
 * "abort sessions" and "reap the tree": wait (bounded by {@link SESSION_DRAIN_MAX_MS}) for the
 * aborted sessions to deregister so the rm does not race a still-writing child. NEVER blocks
 * or throws: when the bound elapses (or the wait itself fails) it logs one hashed breadcrumb
 * and the caller proceeds with the reap. `hashFields` must carry the already-hashed id.
 */
export async function drainBeforeReap(
  wait: () => Promise<{ drained: boolean; waitedMs: number }>,
  log: { warn: (fields: Record<string, unknown>, msg: string) => void },
  hashFields: Record<string, string>,
): Promise<void> {
  try {
    const drain = await wait();
    if (!drain.drained) {
      log.warn(
        { ...hashFields, waitedMs: drain.waitedMs, boundMs: SESSION_DRAIN_MAX_MS },
        "Sessions still registered after the drain bound; reaping anyway",
      );
    }
  } catch (err) {
    log.warn(
      { ...hashFields, errName: err instanceof Error ? err.name : typeof err },
      "Session drain wait threw (non-fatal); reaping anyway",
    );
  }
}

export function waitForUserSessionsToDeregister(userId: string, opts?: { maxMs?: number; stepMs?: number }) {
  return waitForSessionsToDeregister(() => hasRegisteredSessionForUser(userId), opts);
}

export function waitForWorkspaceSessionsToDeregister(workspaceId: string, opts?: { maxMs?: number; stepMs?: number }) {
  return waitForSessionsToDeregister(() => hasRegisteredSessionForWorkspace(workspaceId), opts);
}

/** Abort every session in the process. Called during server shutdown. */
export function abortAllSessions(): void {
  for (const [, session] of activeSessions) {
    session.abort.abort(new SessionAbortError("server_shutdown"));
  }
}

/**
 * Test-only helpers. The runtime never reads from `__test_only__`; tests
 * use `clear()` between cases to scrub the module-level Map. Exposing a
 * dedicated namespace beats exporting `activeSessions` directly because
 * it pins the surface area: any future test-helper additions land here
 * and stay grep-discoverable.
 */
export const __test_only__ = {
  clear: () => {
    activeSessions.clear();
    userWorkspaces.clear();
    activeTurnConversations.clear();
  },
  size: () => activeSessions.size,
  workspaceSize: () => userWorkspaces.size,
};
