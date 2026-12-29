import { vi, type Mock } from "vitest";

/**
 * #3641 F5 — Shared mock scaffolding for cc-dispatcher test files.
 *
 * Both `cc-dispatcher.test.ts` (full 6/6 mock overlap) and
 * `cc-dispatcher-cost.test.ts` (5/6 overlap — omits the `mirrorP0Deduped`
 * spy because it doesn't exercise the W4-orphan path) re-hoisted nearly
 * identical `vi.mock(...)` factory bodies covering the five modules
 * `dispatchSoleurGo` touches: observability, conversation-writer,
 * supabase service, cost-writer, kb-document-resolver. This module
 * centralises those factory bodies.
 *
 * **Hoisting contract** — `vi.mock` is hoisted ABOVE module imports, and
 * so is `vi.hoisted`. The harness file is itself a module the test
 * imports; the test's `vi.mock("...", async () => { const { factory } =
 * await import("@/test/helpers/cc-dispatcher-harness"); return
 * factory({...spies}); })` pattern works because vitest awaits the
 * `vi.mock` factory before resolving the SUT's import graph. The harness
 * itself does NOT call `vi.hoisted` or `vi.mock` — only the test does.
 *
 * Spies are still declared in each consumer test file via `vi.hoisted(() =>
 * ({ mockReportSilentFallback: vi.fn(), ... }))` so the test body can
 * assert against them directly. Each factory takes the relevant spies as
 * parameters and wires them onto the production module's export shape.
 *
 * Five sibling `cc-dispatcher-*.test.ts` files (bash-gate,
 * concierge-context, prefill-guard, real-factory, session-id-writer)
 * stay on bespoke hoists per the plan's harness consumer scoping (1/6
 * mock overlap each — migration would be churn).
 */

export async function observabilityFactory(opts: {
  mockReportSilentFallback: Mock;
  mockMirrorP0Deduped: Mock;
  /** When true, layer a real `TtlDedupMap` over `mirrorWithDebounce`
   *  so the spy `mockReportSilentFallback` honours the 5-minute TTL
   *  (used by cc-dispatcher.test.ts's 3-call-→-1-mirror invariant).
   *  When false, `mirrorWithDebounce` collapses to the spy directly
   *  (cc-dispatcher-cost.test.ts pattern). */
  withTtlDedupWrapper?: boolean;
}): Promise<Record<string, unknown>> {
  const { mockReportSilentFallback, mockMirrorP0Deduped, withTtlDedupWrapper } =
    opts;
  const actual = await vi.importActual<
    typeof import("@/server/observability")
  >("@/server/observability");
  const mirrorWithDebounce = withTtlDedupWrapper
    ? (() => {
        // Reuse the real `TtlDedupMap` (#3639 F3) so the wrapper's dedup
        // bookkeeping stays in lockstep with production — if the
        // TTL/sweep semantics ever change, the 3-call-→-1-mirror
        // assertion in cc-dispatcher.test.ts will not silently drift.
        const dedup = new actual.TtlDedupMap<string>(
          actual.MIRROR_DEBOUNCE_MS,
          Infinity,
        );
        return (
          err: unknown,
          ctx: unknown,
          userId: string,
          errorClass: string,
        ) => {
          if (!dedup.tryClaim(`${userId}:${errorClass}`, Date.now())) return;
          mockReportSilentFallback(err, ctx);
        };
      })()
    : mockReportSilentFallback;
  return {
    ...actual,
    reportSilentFallback: mockReportSilentFallback,
    warnSilentFallback: vi.fn(),
    mirrorWithDebounce,
    mirrorP0Deduped: mockMirrorP0Deduped,
  };
}

export async function conversationWriterFactory(opts: {
  mockUpdateConversationFor: Mock;
}): Promise<Record<string, unknown>> {
  const actual = await vi.importActual<
    typeof import("@/server/conversation-writer")
  >("@/server/conversation-writer");
  return {
    ...actual,
    updateConversationFor: opts.mockUpdateConversationFor,
  };
}

export function costWriterFactory(opts: {
  mockPersistTurnCost?: Mock;
} = {}): Record<string, unknown> {
  return {
    persistTurnCost: opts.mockPersistTurnCost ?? vi.fn(),
  };
}

export async function kbDocumentResolverFactory(opts: {
  mockFetchUserWorkspacePath: Mock;
}): Promise<Record<string, unknown>> {
  const actual = await vi.importActual<
    typeof import("@/server/kb-document-resolver")
  >("@/server/kb-document-resolver");
  return {
    ...actual,
    fetchUserWorkspacePath: opts.mockFetchUserWorkspacePath,
  };
}

/**
 * Build a `conversations` table mock satisfying the workspace_id read added by
 * the messages-workspace_id RLS fix:
 *   `tenant.from("conversations").select("workspace_id").eq("id", id).single()`
 * Returns `{ data: { workspace_id }, error: null }` so the dispatcher has a
 * value to thread into the `messages` INSERT. The workspace_id is configurable
 * (default `"ws-test"`) so per-path tests can assert equality.
 */
function conversationsWorkspaceIdChain(workspaceId: string) {
  return {
    select: () => ({
      eq: () => ({
        single: async () => ({ data: { workspace_id: workspaceId }, error: null }),
      }),
    }),
  };
}

export function supabaseServiceFactory(opts: {
  mockMessagesInsert: Mock;
  /** workspace_id returned by the conversations read (default "ws-test"). */
  mockConversationWorkspaceId?: string;
}): Record<string, unknown> {
  const workspaceId = opts.mockConversationWorkspaceId ?? "ws-test";
  return {
    serverUrl: () => "https://test.supabase.co",
    createServiceClient: () => ({
      from: (table: string) => {
        if (table === "messages") {
          const selectChain = (): Record<string, unknown> => {
            const c: Record<string, unknown> = {
              eq: () => c,
              neq: () => c,
              is: () => c,
              in: () => c,
              order: () => c,
              limit: () => Promise.resolve({ data: [], error: null }),
              then: (resolve: (v: unknown) => void) =>
                resolve({ data: [], error: null }),
            };
            return c;
          };
          return { insert: opts.mockMessagesInsert, select: selectChain };
        }
        if (table === "conversations") {
          return conversationsWorkspaceIdChain(workspaceId);
        }
        throw new Error(`unexpected table in cc-dispatcher harness: ${table}`);
      },
      storage: {
        from: () => ({ download: vi.fn() }),
      },
    }),
  };
}

/**
 * PR-C §2.11 (#3244): cc-dispatcher's user-message + assistant-message
 * inserts now go through `getFreshTenantClient(userId)` instead of the
 * module-level `supabase()` service-role lazy singleton. Reuse the
 * same `mockMessagesInsert` driver so harness consumers don't need to
 * duplicate setup between service-role (attachments injection at
 * `:1421` — PERMANENT) and tenant (the 2 migrated inserts).
 */
export function supabaseTenantFactory(opts: {
  mockMessagesInsert: Mock;
  mockGetMyRevocationStatus?: Mock;
  /** workspace_id returned by the conversations read (default "ws-test"). */
  mockConversationWorkspaceId?: string;
}): Record<string, unknown> {
  const workspaceId = opts.mockConversationWorkspaceId ?? "ws-test";
  return {
    getFreshTenantClient: vi.fn(async () => ({
      from: (table: string) => {
        if (table === "messages") {
          const selectChain = (): Record<string, unknown> => {
            const c: Record<string, unknown> = {
              eq: () => c,
              neq: () => c,
              is: () => c,
              in: () => c,
              order: () => c,
              limit: () => Promise.resolve({ data: [], error: null }),
              then: (resolve: (v: unknown) => void) =>
                resolve({ data: [], error: null }),
            };
            return c;
          };
          return { insert: opts.mockMessagesInsert, select: selectChain };
        }
        if (table === "conversations") {
          return conversationsWorkspaceIdChain(workspaceId);
        }
        throw new Error(`unexpected table in cc-dispatcher harness: ${table}`);
      },
    })),
    mintFounderJwt: vi.fn(),
    // #4440 follow-up to #4418 — mirrors the real RuntimeAuthError surface
    // (`cause` discriminant) so cc-dispatcher's `denied_jti` branch can
    // narrow correctly when a test stages it via `mockResolvedValueOnce`
    // / `mockRejectedValueOnce`. The runtime structure mirrors
    // `lib/supabase/tenant.ts:RuntimeAuthError` exactly.
    RuntimeAuthError: class RuntimeAuthError extends Error {
      public readonly cause: "jwt_mint" | "rotation" | "denied_jti";
      constructor(
        cause: "jwt_mint" | "rotation" | "denied_jti",
        message: string,
      ) {
        super(message);
        this.cause = cause;
        this.name = "RuntimeAuthError";
      }
    },
    // #4440 follow-up to #4418 — agents/dispatcher catch sites call this
    // best-effort RPC to populate the discriminated `revocation_notice`
    // / session_revoked WorkflowEnd reason+deniedAt. Default stub
    // returns null (fail-open); tests override per case via the opt.
    getMyRevocationStatus:
      opts.mockGetMyRevocationStatus ?? vi.fn(async () => null),
  };
}
