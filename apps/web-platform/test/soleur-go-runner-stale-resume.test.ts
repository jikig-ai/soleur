import {
  describe,
  it,
  expect,
  vi,
  beforeEach,
  afterEach,
} from "vitest";
import {
  createMockQueryScripted as createMockQuery,
  makeRecordingEvents as makeEvents,
  flushMicrotasks,
} from "./helpers/soleur-go-fixtures";

// #9538 — mid-stream stale-resume recovery. When the persisted
// `conversations.session_id` points at a Claude Code session that no
// longer exists, `query({ resume })` constructs cleanly and the SDK
// subprocess surfaces `No conversation found with session ID` THROUGH
// the message iterator — landing in `consumeStream`'s catch, not the
// dispatch-time catch that already clears the column (R7). The runner
// must NOT emit terminal `internal_error` (which wedges the
// conversation — every retry re-seeds the same dead id) and must NOT
// `reportSilentFallback` (expected operational behavior, not an
// incident). Instead it fires `DispatchEvents.onStaleResume` so the
// dispatcher can clear `session_id` and re-dispatch cold.
//
// Suite shape mirrors `soleur-go-runner-session-revoked.test.ts`
// (sibling discriminator on the same catch).

const {
  mockReportSilentFallback,
  mockWarnSilentFallback,
  mockMirrorWithDebounce,
} = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
  mockMirrorWithDebounce: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
  warnSilentFallback: mockWarnSilentFallback,
  mirrorWithDebounce: mockMirrorWithDebounce,
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));

vi.mock("@/lib/supabase/tenant", async () => {
  // Re-export the real `RuntimeAuthError` class so `instanceof` checks
  // inside the runner match; substitute `getMyRevocationStatus` (only
  // reachable on the denied_jti sibling arm, never on this one).
  const actual = await vi.importActual<typeof import("@/lib/supabase/tenant")>(
    "@/lib/supabase/tenant",
  );
  return {
    ...actual,
    getMyRevocationStatus: vi.fn().mockResolvedValue(null),
  };
});

import { createSoleurGoRunner } from "@/server/soleur-go-runner";

const STALE_MSG =
  "Claude Code returned an error result: No conversation found with session ID: dead-id";

function makeRunner(mock: ReturnType<typeof createMockQuery>) {
  return createSoleurGoRunner({
    queryFactory: () => mock.query,
    now: () => Date.now(),
    wallClockTriggerMs: 30_000,
  });
}

function dispatchArgs(
  events: ReturnType<typeof makeEvents>,
  sessionId?: string,
) {
  return {
    persona: "command_center" as const,
    conversationId: "conv-stale",
    userId: "user-A",
    userMessage: "hi",
    currentRouting: { kind: "soleur_go_pending" as const },
    events,
    persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    ...(sessionId ? { sessionId } : {}),
  };
}

describe("consumeStream — stale-resume discriminator (#9538)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("stale signature + sessionId → onStaleResume once, no internal_error, no reportSilentFallback, query closed", async () => {
    const mock = createMockQuery();
    const runner = makeRunner(mock);
    const events = makeEvents();
    let activeAtEmit: boolean | null = null;
    const onStaleResume = vi.fn(() => {
      // Load-bearing ordering (AC4): emit must follow closeQuery's
      // activeQueries.delete — a synchronous re-dispatch here can never
      // take the `queryReused` path on the dying entry.
      activeAtEmit = runner.hasActiveQuery("conv-stale");
    });
    events.onStaleResume = onStaleResume;

    await runner.dispatch(dispatchArgs(events, "dead-id"));

    mock.emitError(new Error(STALE_MSG));
    await flushMicrotasks(20);

    expect(onStaleResume).toHaveBeenCalledTimes(1);
    expect(onStaleResume).toHaveBeenCalledWith(
      expect.objectContaining({ deadSessionId: "dead-id" }),
    );
    expect(activeAtEmit).toBe(false);
    // The terminal contract is bypassed entirely — no WorkflowEnd at all
    // (an `internal_error` would disable the client input via
    // `session_ended` and wedge the conversation).
    expect(events._ended).toHaveLength(0);
    // Not an incident — no error-tier Sentry mirror for the stale error.
    // (The warn-tier occurrence marker is asserted separately below.)
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "soleur-go-runner",
        op: "stale-resume-recovery",
      }),
    );
    // Teardown parity — the query closes exactly as emitWorkflowEnded's
    // path would (timers, inputQueue, onCloseQuery hook, map delete).
    expect(mock.closeSpy).toHaveBeenCalled();
    expect(mock.isClosed()).toBe(true);
  });

  it("stale signature WITHOUT sessionId (no resume attempted) → internal_error unchanged", async () => {
    const mock = createMockQuery();
    const runner = makeRunner(mock);
    const events = makeEvents();
    const onStaleResume = vi.fn();
    events.onStaleResume = onStaleResume;

    await runner.dispatch(dispatchArgs(events));

    mock.emitError(new Error(STALE_MSG));
    await flushMicrotasks(20);

    expect(onStaleResume).not.toHaveBeenCalled();
    expect(events._ended).toHaveLength(1);
    expect(events._ended[0]?.status).toBe("internal_error");
    expect(mockReportSilentFallback).toHaveBeenCalled();
  });

  it("non-stale mid-stream error with sessionId → internal_error + reportSilentFallback unchanged", async () => {
    const mock = createMockQuery();
    const runner = makeRunner(mock);
    const events = makeEvents();
    const onStaleResume = vi.fn();
    events.onStaleResume = onStaleResume;

    await runner.dispatch(dispatchArgs(events, "live-id"));

    mock.emitError(new Error("SDK connection reset"));
    await flushMicrotasks(20);

    expect(onStaleResume).not.toHaveBeenCalled();
    expect(events._ended).toHaveLength(1);
    expect(events._ended[0]?.status).toBe("internal_error");
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({ op: "consumeStream" }),
    );
  });

  it("closes the dying query with reason \"stale-resume\" so the close-hook keeps the lease held", async () => {
    // Migration-116: a same-host re-acquire keeps `lease_generation`, so a
    // deferred release from the dying close would tombstone the fresh
    // retry's lease row. The "stale-resume" reason is what lets
    // `handleCcCloseQuery` replicate but skip `handle.release()`.
    const mock = createMockQuery();
    const reasons: (string | undefined)[] = [];
    const runner = createSoleurGoRunner({
      queryFactory: () => mock.query,
      onCloseQuery: (a) => {
        reasons.push(a.reason);
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });
    const events = makeEvents();
    events.onStaleResume = vi.fn();

    await runner.dispatch(dispatchArgs(events, "dead-id"));

    mock.emitError(new Error(STALE_MSG));
    await flushMicrotasks(20);

    expect(reasons).toEqual(["stale-resume"]);
  });

  it("a throwing onStaleResume listener falls back to internal_error (terminal honesty)", async () => {
    const mock = createMockQuery();
    const runner = makeRunner(mock);
    const events = makeEvents();
    events.onStaleResume = vi.fn(() => {
      throw new Error("listener blew up");
    });

    await runner.dispatch(dispatchArgs(events, "dead-id"));

    mock.emitError(new Error(STALE_MSG));
    await flushMicrotasks(20);

    // The listener throw mirrors under its own op AND the turn still ends
    // with a terminal frame — a stranded client (streaming state with no
    // WorkflowEnd) is worse than a failed recovery.
    expect(events._ended).toHaveLength(1);
    expect(events._ended[0]?.status).toBe("internal_error");
    expect(mock.isClosed()).toBe(true);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      expect.any(Error),
      expect.objectContaining({ op: "onStaleResume" }),
    );
  });

  it("stale signature with NO onStaleResume listener → internal_error fallback (bounded consumers)", async () => {
    const mock = createMockQuery();
    const runner = makeRunner(mock);
    const events = makeEvents();
    // Deliberately un-wired — a consumer that doesn't implement the event
    // still gets terminal honesty instead of a silently dead turn. This is
    // also the retry-bound mechanism: the retried turn's events strip the
    // listener, so a repeat signature lands here.
    events.onStaleResume = undefined;

    await runner.dispatch(dispatchArgs(events, "dead-id"));

    mock.emitError(new Error(STALE_MSG));
    await flushMicrotasks(20);

    expect(events._ended).toHaveLength(1);
    expect(events._ended[0]?.status).toBe("internal_error");
    // The warn-tier marker still counts the recovery signal.
    expect(mockWarnSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ op: "stale-resume-recovery" }),
    );
  });

  it("forwards DispatchArgs.contextResetNotice to the query factory", async () => {
    const mock = createMockQuery();
    let captured: { contextResetNotice?: string } | null = null;
    const runner = createSoleurGoRunner({
      queryFactory: (factoryArgs) => {
        captured = factoryArgs;
        return mock.query;
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });
    const events = makeEvents();

    await runner.dispatch({
      ...dispatchArgs(events, "dead-id"),
      contextResetNotice: "RESET-NOTICE",
    });

    expect(captured).not.toBeNull();
    expect(captured!.contextResetNotice).toBe("RESET-NOTICE");
  });
});

describe("soleur-go-runner — pendingReplayContext, onResumeDropped, startingQueries (#13389/#9544)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("prepends >8KB pendingReplayContext once post-wrapUserInput (preserving 8192-char live budget) and clears for warm Turn 2", async () => {
    const pushed: unknown[] = [];
    const mock = createMockQuery();
    const bigReplay =
      "<prior-conversation>\n[User]: " + "R".repeat(10_000) + "\n</prior-conversation>";
    const runner = createSoleurGoRunner({
      queryFactory: (factoryArgs) => {
        factoryArgs.setReplayContext?.(bigReplay);
        void (async () => {
          for await (const msg of factoryArgs.prompt) {
            pushed.push(msg);
          }
        })();
        return mock.query;
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });
    const events = makeEvents();
    const longLive = "L".repeat(6000);

    await runner.dispatch({
      ...dispatchArgs(events),
      userMessage: longLive,
    });
    await runner.dispatch({
      ...dispatchArgs(events),
      userMessage: "second turn",
    });
    await flushMicrotasks(20);

    expect(pushed).toHaveLength(2);
    const first = (pushed[0] as { message: { content: string } }).message.content;
    const second = (pushed[1] as { message: { content: string } }).message.content;
    expect(first.startsWith(`${bigReplay}\n\n`)).toBe(true);
    expect(first.length).toBeGreaterThan(16_000);
    expect(first).toContain(`<user-input>\n${longLive}\n</user-input>`);
    expect(second).not.toContain("<prior-conversation>");
    expect(second).toContain("second turn");
    mock.finish();
    runner.closeAllForShutdown();
  });

  it("wires setReplayContext only when DispatchArgs.replayContext is absent, and forwards currentMessageId", async () => {
    const mock = createMockQuery();
    let seenSetReplay: unknown = "unset";
    let seenMsgId: string | undefined;
    const pushed: unknown[] = [];
    const runner = createSoleurGoRunner({
      queryFactory: (factoryArgs) => {
        seenSetReplay = factoryArgs.setReplayContext;
        seenMsgId = factoryArgs.currentMessageId;
        void (async () => {
          for await (const msg of factoryArgs.prompt) pushed.push(msg);
        })();
        return mock.query;
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });

    await runner.dispatch({
      ...dispatchArgs(makeEvents()),
      currentMessageId: "msg-42",
      replayContext: "<prior-conversation>\n[User]: from-retry\n</prior-conversation>",
    });
    await flushMicrotasks(20);

    expect(seenSetReplay).toBeUndefined();
    expect(seenMsgId).toBe("msg-42");
    const first = (pushed[0] as { message: { content: string } }).message.content;
    expect(first.startsWith("<prior-conversation>\n[User]: from-retry\n</prior-conversation>\n\n")).toBe(true);
  });

  it("seeds state.sessionId = null when queryFactory invokes onResumeDropped (so SDKUserMessage.session_id is '' and DispatchResult.resumeSessionId is undefined)", async () => {
    const pushed: unknown[] = [];
    const mock = createMockQuery();
    const runner = createSoleurGoRunner({
      queryFactory: (factoryArgs) => {
        factoryArgs.onResumeDropped?.();
        void (async () => {
          for await (const msg of factoryArgs.prompt) pushed.push(msg);
        })();
        return mock.query;
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });

    const res = await runner.dispatch(dispatchArgs(makeEvents(), "sess-A"));
    await flushMicrotasks(20);

    expect(res.resumeSessionId).toBeUndefined();
    expect(pushed).toHaveLength(1);
    expect((pushed[0] as { session_id: string }).session_id).toBe("");
  });

  it("serializes concurrent cold-start dispatches via startingQueries barrier, exposes hasActiveQuery during factory await, and releases before rethrow on factory error", async () => {
    let resolveFactory!: (q: ReturnType<typeof createMockQuery>["query"]) => void;
    let factoryCalls = 0;
    const pushed: unknown[] = [];
    const mock = createMockQuery();

    const runner = createSoleurGoRunner({
      queryFactory: (factoryArgs) => {
        factoryCalls += 1;
        factoryArgs.setReplayContext?.("<prior-conversation>\n[User]: prev\n</prior-conversation>");
        void (async () => {
          for await (const msg of factoryArgs.prompt) pushed.push(msg);
        })();
        return new Promise((res) => {
          resolveFactory = res;
        });
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });

    const p1 = runner.dispatch({ ...dispatchArgs(makeEvents()), userMessage: "turn-1" });
    await flushMicrotasks(5);
    expect(runner.hasActiveQuery("conv-stale")).toBe(true);

    const p2 = runner.dispatch({ ...dispatchArgs(makeEvents()), userMessage: "turn-2" });
    await flushMicrotasks(5);
    expect(factoryCalls).toBe(1);

    resolveFactory(mock.query);
    const [r1, r2] = await Promise.all([p1, p2]);
    await flushMicrotasks(20);

    expect(factoryCalls).toBe(1);
    expect(r1.queryReused).toBe(false);
    expect(r2.queryReused).toBe(true);
    expect(pushed).toHaveLength(2);
    expect((pushed[0] as { message: { content: string } }).message.content).toContain("turn-1");
    expect((pushed[0] as { message: { content: string } }).message.content).toContain("<prior-conversation>");
    expect((pushed[1] as { message: { content: string } }).message.content).toContain("turn-2");
    expect((pushed[1] as { message: { content: string } }).message.content).not.toContain("<prior-conversation>");

    // Factory error releases barrier BEFORE rethrow so hasActiveQuery is false in catch
    const failRunner = createSoleurGoRunner({
      queryFactory: async () => {
        throw new Error("factory boom");
      },
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });
    let activeInCatch: boolean | null = null;
    try {
      await failRunner.dispatch(dispatchArgs(makeEvents()));
    } catch {
      activeInCatch = failRunner.hasActiveQuery("conv-stale");
    }
    expect(activeInCatch).toBe(false);
    mock.finish();
    runner.closeAllForShutdown();
  });

  it("cancels in-flight startingQueries on closeConversation/closeAllForShutdown, fires onCloseQuery teardown, and exposes hasWarmQuery=false while starting", async () => {
    let resolveFactory!: (q: ReturnType<typeof createMockQuery>["query"]) => void;
    const mock = createMockQuery();
    const closeSpy = vi.spyOn(mock.query, "close");
    const onCloseQuery = vi.fn();
    const pushed: unknown[] = [];

    const runner = createSoleurGoRunner({
      queryFactory: (factoryArgs) => {
        void (async () => {
          for await (const msg of factoryArgs.prompt) pushed.push(msg);
        })();
        return new Promise((res) => {
          resolveFactory = res;
        });
      },
      onCloseQuery,
      now: () => Date.now(),
      wallClockTriggerMs: 30_000,
    });

    const p = runner.dispatch(dispatchArgs(makeEvents()));
    await flushMicrotasks(5);
    expect(runner.hasActiveQuery("conv-stale")).toBe(true);
    expect(runner.hasWarmQuery?.("conv-stale")).toBe(false);

    // Stop / disconnect arrives mid-startup while queryFactory is awaiting DB/workspace
    runner.closeConversation("conv-stale", "disconnected");
    resolveFactory(mock.query);
    await p;
    await flushMicrotasks(10);

    expect(closeSpy).toHaveBeenCalledOnce();
    expect(onCloseQuery).toHaveBeenCalledWith({
      conversationId: "conv-stale",
      userId: "user-A",
      reason: "disconnected",
    });
    expect(runner.hasActiveQuery("conv-stale")).toBe(false);
    expect(runner.activeQueriesSize()).toBe(0);
    expect(pushed).toHaveLength(0);
  });
});
