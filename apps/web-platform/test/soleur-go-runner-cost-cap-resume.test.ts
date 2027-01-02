import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";

// Mock observability BEFORE importing the runner so the managed-soft-cap
// warn and any silent-fallback assertions inspect the mocks.
const { mockReportSilentFallback, mockWarnSilentFallback } = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
  warnSilentFallback: mockWarnSilentFallback,
  mirrorWithDebounce: vi.fn(),
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));

import {
  createSoleurGoRunner,
  type QueryFactory,
  type WorkflowEnd,
  CAP_PROMPT_PARK_MS,
} from "@/server/soleur-go-runner";
import {
  createMockQueryLean as createMockQuery,
  flushMicrotasks,
  makeAssistant,
  makeResult,
} from "./helpers/soleur-go-fixtures";
import {
  PendingPromptRegistry,
  makePendingPromptKey,
  COST_CAP_TOOL_USE_ID_PREFIX,
} from "@/server/pending-prompt-registry";
import { mintConversationId, mintPromptId } from "@/lib/branded-ids";
import type { WSMessage } from "@/lib/types";

type InteractivePromptEvent = Extract<WSMessage, { type: "interactive_prompt" }>;

// feat-cc-cap-raise-resume (#9565) — resumable per-conversation cost cap.
//
// Invariants under test:
//   (a) Managed sessions (credential.scheme === "oauth_token", captured via
//       the `setAuthScheme` sink) are NEVER hard-ended by the
//       per-conversation cap — no `cost_ceiling`, Query stays open.
//   (b) Managed soft-warn: crossing `managedWarnCapUsd` emits exactly one
//       warnSilentFallback per ActiveQuery.
//   (c) BYOK sessions keep the cap but it is RESUMABLE: cap breach emits an
//       `interactive_prompt` (kind "ask_user", sentinel `cost-cap:` toolUseId)
//       instead of `emitWorkflowEnded`, and the conversation parks
//       (awaitingUser → reapIdle skips).
//   (d) `applyCostCapRaise` with a raise tier sets the per-conversation
//       override, fires `persistCostCapOverride`, and resumes the Query.
//   (e) "Keep the cap" un-parks without raising and drops the parked message.
//   (f) A send while over cap (enforced session) is PARKED, not pushed to the
//       SDK, and re-emits the raise prompt.
//   (g) With no prompt machinery (`pendingPrompts`/`emitInteractivePrompt`
//       absent), cap breach falls back to legacy `cost_ceiling` teardown.
//   (h) Unknown / stale authScheme ⇒ enforce (fail toward protective).

function makeEvents() {
  return {
    onText: vi.fn(),
    onToolUse: vi.fn(),
    onWorkflowDetected: vi.fn(),
    onWorkflowEnded: vi.fn<(end: WorkflowEnd) => void>(),
    onResult: vi.fn(),
  };
}

function makeDispatchArgs(
  overrides: Partial<Parameters<ReturnType<typeof createSoleurGoRunner>["dispatch"]>[0]> = {},
) {
  return {
    persona: "command_center" as const,
    conversationId: "conv-cap",
    userId: "u1",
    userMessage: "hello",
    currentRouting: { kind: "soleur_go_pending" as const },
    events: makeEvents(),
    persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  };
}

/** The end of a text of ours that is all the founder gets. */
const WAITS = { authFailure: false, failed: true, status: "waiting_for_user" };

describe("soleur-go-runner resumable cost cap (#9565)", () => {
  let registry: PendingPromptRegistry;
  let promptEvents: Array<{ userId: string; event: InteractivePromptEvent }>;
  let emitInteractivePrompt: ReturnType<
    typeof vi.fn<(userId: string, event: InteractivePromptEvent) => void>
  >;

  beforeEach(() => {
    vi.useFakeTimers({ now: 0 });
    registry = new PendingPromptRegistry({ nowFn: () => Date.now() });
    promptEvents = [];
    emitInteractivePrompt = vi.fn<
      (userId: string, event: InteractivePromptEvent) => void
    >((userId: string, event: InteractivePromptEvent) => {
      promptEvents.push({ userId, event });
    });
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("managed session (oauth_token) never receives cost_ceiling at cap breach", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("oauth_token");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      managedWarnCapUsd: 50,
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events }));

    mock.emit(makeResult({ totalCostUsd: 5.0 }));
    await flushMicrotasks(10);

    const ends = events.onWorkflowEnded.mock.calls.map((c) => c[0]);
    expect(ends.some((e) => e.status === "cost_ceiling")).toBe(false);
    expect(runner.activeQueriesSize()).toBe(1);
    expect(promptEvents).toHaveLength(0);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("managed soft-cap warns once per ActiveQuery at managedWarnCapUsd", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("oauth_token");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      managedWarnCapUsd: 3.0,
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    await runner.dispatch(makeDispatchArgs());

    mock.emit(makeResult({ totalCostUsd: 2.0 }));
    await flushMicrotasks(10);
    mock.emit(makeResult({ totalCostUsd: 4.0 }));
    await flushMicrotasks(10);
    mock.emit(makeResult({ totalCostUsd: 9.0 }));
    await flushMicrotasks(10);

    const warnCalls = mockWarnSilentFallback.mock.calls.filter((c) => {
      const ctx = c[1] as { op?: string } | undefined;
      return ctx?.op === "managed-soft-cap";
    });
    expect(warnCalls).toHaveLength(1);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("BYOK cap breach emits an ask_user interactive_prompt and keeps the Query open", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events }));

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);

    // No cost_ceiling teardown — the prompt path replaces it.
    const ends = events.onWorkflowEnded.mock.calls.map((c) => c[0]);
    expect(ends.some((e) => e.status === "cost_ceiling")).toBe(false);
    expect(runner.activeQueriesSize()).toBe(1);
    expect(mock.isClosed()).toBe(false);

    expect(promptEvents).toHaveLength(1);
    const ev = promptEvents[0].event;
    expect(ev.kind).toBe("ask_user");
    const payload = ev.payload as { question: string; options: string[]; multiSelect: boolean };
    expect(payload.multiSelect).toBe(false);
    expect(payload.options.some((o) => o.startsWith("Raise to $"))).toBe(true);
    expect(payload.options).toContain("Keep the cap");

    // The registry record carries the sentinel toolUseId.
    const key = makePendingPromptKey(
      "u1",
      mintConversationId("conv-cap"),
      mintPromptId(ev.promptId),
    );
    const record = registry.get(key, "u1");
    expect(record?.toolUseId.startsWith(COST_CAP_TOOL_USE_ID_PREFIX)).toBe(true);

    // Parked inside the bounded window (CAP_PROMPT_PARK_MS = 5.5 min):
    // the Query survives and awaitingUser blocks idle reaping.
    vi.advanceTimersByTime(4 * 60 * 1000);
    expect(runner.activeQueriesSize()).toBe(1);
    expect(mock.isClosed()).toBe(false);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("applyCostCapRaise sets the override, persists it, and resumes", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      return mock.query;
    });
    const persistCap = vi.fn().mockResolvedValue(undefined);
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events, persistCostCapOverride: persistCap }));

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);
    expect(promptEvents).toHaveLength(1);

    const ok = runner.applyCostCapRaise({
      conversationId: "conv-cap",
      response: "Raise to $10",
    });
    expect(ok).toBe(true);
    expect(persistCap).toHaveBeenCalledWith(10);

    // Resume: subsequent result under the new cap does not re-prompt.
    mock.emit(makeResult({ totalCostUsd: 5.0 }));
    await flushMicrotasks(10);
    expect(promptEvents).toHaveLength(1);
    const ends = events.onWorkflowEnded.mock.calls.map((c) => c[0]);
    expect(ends.some((e) => e.status === "cost_ceiling")).toBe(false);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("over-cap send parks the user message instead of pushing to the SDK", async () => {
    const mock = createMockQuery();
    // Capture the factory's `prompt` async iterable — pushUserMessage
    // feeds it via inputQueue; collect what the SDK would consume.
    const pushed: Array<{ content: unknown }> = [];
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      void (async () => {
        for await (const m of args.prompt) {
          pushed.push(m.message as { content: unknown });
        }
      })();
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events }));
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(1);

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);
    expect(promptEvents).toHaveLength(1);

    // Follow-up send while over cap: parked + prompt re-emitted, NO push.
    await runner.dispatch(
      makeDispatchArgs({ events, userMessage: "continue the work" }),
    );
    await flushMicrotasks(10);
    expect(promptEvents.length).toBeGreaterThanOrEqual(2);
    expect(pushed).toHaveLength(1);

    // Raise releases the parked message into the live Query.
    const ok = runner.applyCostCapRaise({
      conversationId: "conv-cap",
      response: "Raise to $10",
    });
    expect(ok).toBe(true);
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(2);
    expect(String(pushed[1].content)).toContain("continue the work");
    mock.finish();
    await flushMicrotasks(5);
  });

  // #14980: an amount below what was spent would be accepted, and the message held again.
  it.each([
    [8, "$10", ["$10", "$25"]],
    [8, "$25", ["$10", "$25"]],
    [5, "$10", ["$10", "$25"]],
    [30, "$60", ["$60"]],
  ])("cap $2, spent $%i: raising to %s sends the held message", async (spent, amount, offered) => {
    const mock = createMockQuery();
    const pushed: unknown[] = [];
    const runner = createSoleurGoRunner({
      queryFactory: (args) => {
        args.setAuthScheme?.("api_key");
        void (async () => {
          for await (const m of args.prompt) pushed.push(m.message.content);
        })();
        return mock.query;
      },
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 2 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    await runner.dispatch(makeDispatchArgs());
    mock.emit(makeResult({ totalCostUsd: spent }));
    await flushMicrotasks(10);
    await runner.dispatch(makeDispatchArgs({ userMessage: "continue the work" }));
    await flushMicrotasks(10);
    const { options } = promptEvents.at(-1)!.event.payload as { options: string[] };
    expect(options).toEqual([...offered.map((o) => `Raise to ${o}`), "Keep the cap"]);
    expect(pushed).toHaveLength(1);

    const asked = promptEvents.length;
    expect(runner.applyCostCapRaise({ conversationId: "conv-cap", response: `Raise to ${amount}` })).toBe(true);
    await flushMicrotasks(10);
    expect(String(pushed[1])).toContain("continue the work");
    expect(promptEvents).toHaveLength(asked);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("an amount that was passed while the founder decided is not accepted: a new question comes", async () => {
    const mock = createMockQuery();
    const runner = createSoleurGoRunner({
      queryFactory: (args) => {
        args.setAuthScheme?.("api_key");
        return mock.query;
      },
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 2 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    await runner.dispatch(makeDispatchArgs());
    await runner.dispatch(makeDispatchArgs({ userMessage: "two" }));
    mock.emit(makeResult({ totalCostUsd: 3 }));
    await flushMicrotasks(10);
    mock.emit(makeResult({ totalCostUsd: 4 }));
    await flushMicrotasks(10);
    const asked = promptEvents.length;
    expect(runner.applyCostCapRaise({ conversationId: "conv-cap", response: "Raise to $5" })).toBe(false);
    expect(promptEvents).toHaveLength(asked + 1);
    expect((promptEvents.at(-1)!.event.payload as { options: string[] }).options).toEqual(["Raise to $10", "Raise to $25", "Keep the cap"]);
    mock.finish();
    await flushMicrotasks(5);
  });

  // #14806: the parked message would otherwise vanish without a word when its workspace's files are replaced.
  it("a message parked at the cap is told when the workspace changes", async () => {
    const mock = createMockQuery();
    const runner = createSoleurGoRunner({
      queryFactory: (args) => {
        args.setAuthScheme?.("api_key");
        return mock.query;
      },
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = { ...makeEvents(), onStoppedByWorkspaceChange: vi.fn() };
    await runner.dispatch(makeDispatchArgs({ events }));
    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);
    await runner.dispatch(makeDispatchArgs({ events, userMessage: "continue the work" }));
    await flushMicrotasks(10);
    runner.closeConversation("conv-cap", "workspace-stale");
    expect(events.onStoppedByWorkspaceChange.mock.calls).toEqual([[""]]);
  });

  it("Keep-the-cap un-parks without raising and drops the parked message", async () => {
    const mock = createMockQuery();
    const pushed: Array<{ content: unknown }> = [];
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      void (async () => {
        for await (const m of args.prompt) {
          pushed.push(m.message as { content: unknown });
        }
      })();
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events }));

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);
    await runner.dispatch(
      makeDispatchArgs({ events, userMessage: "continue the work" }),
    );
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(1); // parked

    const ok = runner.applyCostCapRaise({
      conversationId: "conv-cap",
      response: "Keep the cap",
    });
    expect(ok).toBe(true);
    await flushMicrotasks(10);

    // Parked message dropped (honest copy on the wire), cap unchanged —
    // the next send re-prompts instead of spending.
    expect(pushed).toHaveLength(1);
    const text = events.onText.mock.calls.map((c) => c[0]).join("\n");
    expect(text).toContain("wasn't sent");

    await runner.dispatch(
      makeDispatchArgs({ events, userMessage: "again" }),
    );
    await flushMicrotasks(10);
    expect(promptEvents.length).toBeGreaterThanOrEqual(3);
    expect(pushed).toHaveLength(1);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("rejects an invalid or stale tier response", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    await runner.dispatch(makeDispatchArgs());
    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);

    expect(
      runner.applyCostCapRaise({ conversationId: "conv-cap", response: "yes please" }),
    ).toBe(false);
    // A tier at/below the effective cap must not apply either.
    expect(
      runner.applyCostCapRaise({ conversationId: "conv-cap", response: "Raise to $1" }),
    ).toBe(false);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("legacy fallback: no prompt machinery ⇒ cost_ceiling teardown as before", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events }));

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);

    const ends = events.onWorkflowEnded.mock.calls.map((c) => c[0]);
    expect(ends.some((e) => e.status === "cost_ceiling")).toBe(true);
    expect(runner.activeQueriesSize()).toBe(0);
  });

  it("unknown authScheme (no sink call) still enforces the cap", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>(() => mock.query);
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const events = makeEvents();
    await runner.dispatch(makeDispatchArgs({ events }));

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);

    // Prompt path fires — the cap is enforced (fail toward protective).
    expect(promptEvents).toHaveLength(1);
    mock.finish();
    await flushMicrotasks(5);
  });

  // #14551: the message after the one that crossed the cap was sent already, and its answer runs while the founder decides.
  it.each<[string, string, (r: ReturnType<typeof createSoleurGoRunner>, send: (m: string) => Promise<unknown>) => unknown]>([
    ["raising the cap", "(Cost cap raised to $10 — continuing.)", (r) => r.applyCostCapRaise({ conversationId: "conv-cap", response: "Raise to $10" })],
    ["keeping the cap", "Cost cap unchanged", (r) => r.applyCostCapRaise({ conversationId: "conv-cap", response: "Keep the cap" })],
    ["letting the question expire", "prompt expired", () => vi.advanceTimersByTime(CAP_PROMPT_PARK_MS + 1000)],
    ["sending two more messages", "was replaced", async (_r, send) => (await send("three"), await send("four"))],
  ])("%s beside a running answer: our text gets its own end, and the answer its bubble back", async (_name, ours, act) => {
    const mock = createMockQuery();
    const ids: Array<string | undefined> = [];
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      void (async () => {
        for await (const m of args.prompt) ids.push(m.uuid);
      })();
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const log: unknown[] = [];
    const events = { ...makeEvents(), onText: (t: string) => void log.push(t), onTextTurnEnd: (t: unknown) => void log.push(t) };
    const send = async (userMessage: string) => {
      await runner.dispatch(makeDispatchArgs({ events, userMessage }));
      await flushMicrotasks(10);
    };
    await send("one");
    await send("two");
    mock.emit({ ...makeResult({ totalCostUsd: 1.5 }), user_message_uuids: [ids[0]] } as never);
    mock.emit(makeAssistant({ content: [{ type: "text", text: "Answer to two" }] }));
    await flushMicrotasks(10);
    expect(promptEvents).toHaveLength(1);
    log.length = 0;
    await act(runner, send);
    await flushMicrotasks(10);
    expect(log).toEqual([expect.stringContaining(ours), { authFailure: false, failed: true }, "Answer to two"]);
    mock.finish();
    await flushMicrotasks(5);
  });

  // Nothing else would save the text, close its bubble or say that the conversation waits for the founder.
  it.each<[string, boolean, string, unknown[], (r: ReturnType<typeof createSoleurGoRunner>) => unknown]>([
    ["keeping the cap", true, "Cost cap unchanged", [WAITS], (r) => r.applyCostCapRaise({ conversationId: "conv-cap", response: "Keep the cap" })],
    ["letting the question expire", true, "prompt expired", [WAITS], () => vi.advanceTimersByTime(CAP_PROMPT_PARK_MS + 1000)],
    ["raising it, no message held", false, "(Cost cap raised to $10. Send a message to continue.)", [WAITS], (r) => r.applyCostCapRaise({ conversationId: "conv-cap", response: "Raise to $10" })],
    ["raising it for a held message", true, "(Cost cap raised to $10 — continuing.)", [], (r) => r.applyCostCapRaise({ conversationId: "conv-cap", response: "Raise to $10" })],
  ])("%s with no answer running: our text ends the turn unless an answer follows", async (_name, held, ours, ends, act) => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    const log: unknown[] = [];
    const events = { ...makeEvents(), onText: (t: string) => void log.push(t), onTextTurnEnd: (t: unknown) => void log.push(t) };
    await runner.dispatch(makeDispatchArgs({ events, userMessage: "one" }));
    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);
    if (held) await runner.dispatch(makeDispatchArgs({ events, userMessage: "two" }));
    log.length = 0;
    await act(runner);
    await flushMicrotasks(10);
    expect(log).toEqual([expect.stringContaining(ours), ...ends]);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("park timer expiry un-parks the conversation so idle reaping resumes", async () => {
    const mock = createMockQuery();
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 1.0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });
    await runner.dispatch(makeDispatchArgs());

    mock.emit(makeResult({ totalCostUsd: 1.5 }));
    await flushMicrotasks(10);
    expect(promptEvents).toHaveLength(1);

    // Park timer fires at CAP_PROMPT_PARK_MS; afterwards the conversation
    // rejoins normal idle reaping (no permanent park).
    vi.advanceTimersByTime(CAP_PROMPT_PARK_MS + 1000);
    await flushMicrotasks(10);
    vi.advanceTimersByTime(15 * 60 * 1000);
    expect(runner.reapIdle()).toBe(1);
    expect(runner.activeQueriesSize()).toBe(0);
  });

  it("pendingReplayContext survives a cold-start cost-cap park and is consumed on raise resume (#13389)", async () => {
    const mock = createMockQuery();
    const pushed: Array<{ content: unknown }> = [];
    const factory = vi.fn<QueryFactory>((args) => {
      args.setAuthScheme?.("api_key");
      args.setReplayContext?.("<prior-conversation>\n[User]: earlier\n</prior-conversation>");
      void (async () => {
        for await (const m of args.prompt) {
          pushed.push(m.message as { content: unknown });
        }
      })();
      return mock.query;
    });
    const runner = createSoleurGoRunner({
      queryFactory: factory,
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: 0 },
      pendingPrompts: registry,
      emitInteractivePrompt,
    });

    // Cold-start dispatch while already at effectiveCap (0 >= 0) parks
    // the message without pushing to the SDK.
    await runner.dispatch(makeDispatchArgs({ userMessage: "resumed question" }));
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(0);
    expect(promptEvents).toHaveLength(1);

    // Raising the cap flushes the parked message AND consumes pendingReplayContext once.
    const ok = runner.applyCostCapRaise({
      conversationId: "conv-cap",
      response: "Raise to $10",
    });
    expect(ok).toBe(true);
    await flushMicrotasks(10);

    expect(pushed).toHaveLength(1);
    const first = String(pushed[0]?.content);
    expect(first.startsWith("<prior-conversation>\n[User]: earlier\n</prior-conversation>\n\n")).toBe(true);
    expect(first).toContain("resumed question");

    // Subsequent warm turn does not re-prepend replay context.
    await runner.dispatch(makeDispatchArgs({ userMessage: "follow-up" }));
    await flushMicrotasks(10);
    expect(pushed).toHaveLength(2);
    expect(String(pushed[1]?.content)).not.toContain("<prior-conversation>");

    mock.finish();
    await flushMicrotasks(5);
  });

  // #14551 — one "capped" event per crossing, although the raise prompt goes out again on every send over the cap.
  const cappedEvents = () =>
    mockWarnSilentFallback.mock.calls.filter((c) => c[1]?.op === "chat-turn-stop" && c[1]?.tags?.outcome === "capped");

  async function startCapped(withPrompts = true, cap = 1.0) {
    mockWarnSilentFallback.mockClear();
    const mock = createMockQuery();
    const runner = createSoleurGoRunner({
      queryFactory: vi.fn<QueryFactory>((args) => {
        args.setAuthScheme?.("api_key");
        return mock.query;
      }),
      now: () => Date.now(),
      defaultCostCaps: { perWorkflow: {}, default: cap },
      ...(withPrompts ? { pendingPrompts: registry, emitInteractivePrompt } : {}),
    });
    await runner.dispatch(makeDispatchArgs());
    const cost = async (totalCostUsd: number) => {
      mock.emit(makeResult({ totalCostUsd }));
      await flushMicrotasks(10);
    };
    return { mock, runner, cost };
  }

  it("a crossing is reported once: repeat sends and an invalid answer prompt again without a new event", async () => {
    const { mock, runner, cost } = await startCapped();
    await cost(0.5);
    expect(cappedEvents()).toHaveLength(0);
    await cost(1.5);
    expect(cappedEvents()).toHaveLength(1);
    await runner.dispatch(makeDispatchArgs({ userMessage: "again" }));
    await runner.dispatch(makeDispatchArgs({ userMessage: "and again" }));
    runner.applyCostCapRaise({ conversationId: "conv-cap", response: "yes please" });
    await flushMicrotasks(10);
    expect(promptEvents.length).toBeGreaterThanOrEqual(3);
    expect(cappedEvents()).toHaveLength(1);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("crossing the raised cap is a new crossing", async () => {
    const { mock, runner, cost } = await startCapped();
    await cost(1.5);
    expect(runner.applyCostCapRaise({ conversationId: "conv-cap", response: "Raise to $10" })).toBe(true);
    await cost(2);
    expect(cappedEvents()).toHaveLength(1);
    await cost(20);
    expect(cappedEvents()).toHaveLength(2);
    mock.finish();
    await flushMicrotasks(5);
  });

  it("a crossing with no prompt machinery is reported once too", async () => {
    const { cost } = await startCapped(false);
    await cost(1.5);
    expect(cappedEvents()).toHaveLength(1);
  });

  it("a conversation that starts over its cap is reported once", async () => {
    const { mock, runner } = await startCapped(true, 0);
    await flushMicrotasks(10);
    await runner.dispatch(makeDispatchArgs({ userMessage: "again" }));
    await flushMicrotasks(10);
    expect(cappedEvents()).toHaveLength(1);
    mock.finish();
    await flushMicrotasks(5);
  });
});
