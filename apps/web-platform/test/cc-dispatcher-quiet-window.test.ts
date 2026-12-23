import { describe, it, expect, vi, beforeEach } from "vitest";
import type { NewAgentSessionsPausedRead } from "@/lib/feature-flags/server";

// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// fail-closed quiet-window kill-switch at the Concierge dispatch boundary:
//   - authoritative paused:true OR unknown flag refuses cold conversations with
//     maintenance message + WARN breadcrumb (level >= 40) carrying hashed userId only
//   - warm conversations (live Query) are never refused or closed
//   - zero synthetic exemption (QUIET_WINDOW_EXEMPT_USER_ID refused)

const {
  mockReadPausedDetailed,
  mockReportSilentFallback,
  mockMirrorP0Deduped,
  mockLogInfo,
  mockLogWarn,
  mockFetchUserWorkspacePath,
  mockMessagesInsert,
  mockUpdateConversationFor,
} = vi.hoisted(() => ({
  mockReadPausedDetailed: vi.fn<() => Promise<NewAgentSessionsPausedRead>>(),
  mockReportSilentFallback: vi.fn(),
  mockMirrorP0Deduped: vi.fn(),
  mockLogInfo: vi.fn(),
  mockLogWarn: vi.fn(),
  mockFetchUserWorkspacePath: vi.fn(),
  mockMessagesInsert: vi.fn().mockResolvedValue({ error: null }),
  mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }),
}));

vi.mock("@/lib/feature-flags/server", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/feature-flags/server")>()),
  readNewAgentSessionsPausedDetailed: mockReadPausedDetailed,
}));

vi.mock("@/server/observability", async () => {
  const { observabilityFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return observabilityFactory({
    mockReportSilentFallback,
    mockMirrorP0Deduped,
    withTtlDedupWrapper: true,
  });
});

vi.mock("@/server/conversation-writer", async () => {
  const { conversationWriterFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return conversationWriterFactory({ mockUpdateConversationFor });
});

vi.mock("@/server/cost-writer", async () => {
  const { costWriterFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return costWriterFactory();
});

vi.mock("@/server/kb-document-resolver", async () => {
  const { kbDocumentResolverFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return kbDocumentResolverFactory({ mockFetchUserWorkspacePath });
});

vi.mock("@/lib/supabase/tenant", async () => {
  const { supabaseTenantFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return supabaseTenantFactory({
    mockMessagesInsert,
    mockConversationWorkspaceId: "ws-A",
  });
});

vi.mock("@/lib/supabase/service", async () => {
  const { supabaseServiceFactory } = await import(
    "@/test/helpers/cc-dispatcher-harness"
  );
  return supabaseServiceFactory({
    mockMessagesInsert,
    mockConversationWorkspaceId: "ws-A",
  });
});

vi.mock("@/server/cc-reprovision", () => ({
  reprovisionWorkspaceOnDispatch: vi.fn().mockResolvedValue("ok"),
}));

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, error: vi.fn(), warn: mockLogWarn, debug: vi.fn() },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockLogWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));

import {
  dispatchSoleurGo,
  __setCcRunnerForTests,
  __resetDispatcherForTests,
  activeCcQueryCount,
} from "@/server/cc-dispatcher";
import {
  QUIET_WINDOW_MESSAGE,
  __resetQuietWindowCountersForTests,
} from "@/server/quiet-window";

function stubRunner(opts: { warm: boolean }) {
  return {
    dispatch: vi.fn(async () => {}),
    hasActiveQuery: () => opts.warm,
    activeQueriesSize: () => (opts.warm ? 1 : 0),
    reapIdle: () => 0,
    closeConversation: vi.fn(),
    respondToToolUse: () => false,
    notifyAwaitingUser: () => {},
    // biome-ignore lint/suspicious/noExplicitAny: minimal stub
  } as any;
}

function args(
  sendToClient: ReturnType<typeof vi.fn>,
  userId = "u-qw",
): Parameters<typeof dispatchSoleurGo>[0] {
  return {
    persona: "command_center" as const,
    userId,
    conversationId: "conv-1",
    userMessage: "hi",
    currentRouting: { kind: "soleur_go_pending" as const },
    sendToClient: sendToClient as unknown as Parameters<typeof dispatchSoleurGo>[0]["sendToClient"],
    persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
  };
}

function errorFrames(sendToClient: ReturnType<typeof vi.fn>) {
  return sendToClient.mock.calls
    .map(([, msg]) => msg as { type?: string; message?: string; errorCode?: string })
    .filter((m) => m && m.type === "error");
}

describe("cc-dispatcher quiet-window kill-switch (#8211, Vehicle #3 Ref #14081)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    __resetDispatcherForTests();
    __resetQuietWindowCountersForTests();
    mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: false });
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/ws-quiet-window");
    mockMessagesInsert.mockResolvedValue({ error: null });
    mockUpdateConversationFor.mockResolvedValue({ ok: true });
  });

  function setPaused(on: boolean) {
    mockReadPausedDetailed.mockResolvedValue({ status: "authoritative", paused: on });
  }

  it("flag ON + cold conversation: refuses with maintenance message, no errorCode, runner never reached", async () => {
    setPaused(true);
    const runner = stubRunner({ warm: false });
    __setCcRunnerForTests(runner);
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo(args(sendToClient));

    const errs = errorFrames(sendToClient);
    expect(errs).toHaveLength(1);
    expect(errs[0].message).toBe(QUIET_WINDOW_MESSAGE);
    expect(errs[0].errorCode).toBeUndefined();
    expect(runner.dispatch).not.toHaveBeenCalled();
  });

  it("unknown flag + cold conversation: fails CLOSED with maintenance message", async () => {
    mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason: "stale" });
    const runner = stubRunner({ warm: false });
    __setCcRunnerForTests(runner);
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo(args(sendToClient));

    expect(errorFrames(sendToClient)).toHaveLength(1);
    expect(runner.dispatch).not.toHaveBeenCalled();
  });

  it("flag ON + cold: writes nothing (no message INSERT, no ownership/status write) and no Sentry mirror", async () => {
    setPaused(true);
    __setCcRunnerForTests(stubRunner({ warm: false }));

    await dispatchSoleurGo(args(vi.fn().mockReturnValue(true)));

    expect(mockMessagesInsert).not.toHaveBeenCalled();
    expect(mockUpdateConversationFor).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("flag ON + cold: WARN breadcrumb (never info) carries hashed user id and never raw id", async () => {
    setPaused(true);
    __setCcRunnerForTests(stubRunner({ warm: false }));

    await dispatchSoleurGo(args(vi.fn().mockReturnValue(true), "raw-user-id-xyz"));

    const infoCrumbs = mockLogInfo.mock.calls.filter(
      ([, msg]) =>
        msg === "quiet-window: refused a new agent session (new-sessions-paused)",
    );
    expect(infoCrumbs).toHaveLength(0);

    const warnCrumbs = mockLogWarn.mock.calls.filter(
      ([, msg]) =>
        msg === "quiet-window: refused a new agent session (new-sessions-paused)",
    );
    expect(warnCrumbs).toHaveLength(1);
    expect(warnCrumbs[0][0]).toMatchObject({ surface: "cc-dispatcher" });
    expect(JSON.stringify(warnCrumbs[0][0])).not.toContain("raw-user-id-xyz");
    expect(warnCrumbs[0][0]).not.toHaveProperty("userId");
  });

  it("flag ON + cold start in startingQueries (hasActiveQuery=true, hasWarmQuery=false): still refused, runner never reached", async () => {
    setPaused(true);
    const runner = {
      ...stubRunner({ warm: false }),
      hasActiveQuery: () => true,
      hasWarmQuery: () => false,
    };
    __setCcRunnerForTests(runner);
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo(args(sendToClient));

    expect(errorFrames(sendToClient)).toHaveLength(1);
    expect(errorFrames(sendToClient)[0].message).toBe(QUIET_WINDOW_MESSAGE);
    expect(runner.dispatch).not.toHaveBeenCalled();
  });

  it("flag ON + WARM conversation (live Query): NOT refused, the turn dispatches to the running session", async () => {
    setPaused(true);
    const runner = stubRunner({ warm: true });
    __setCcRunnerForTests(runner);
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo(args(sendToClient));

    expect(runner.dispatch).toHaveBeenCalledTimes(1);
    expect(
      errorFrames(sendToClient).filter((e) => e.message === QUIET_WINDOW_MESSAGE),
    ).toHaveLength(0);
    expect(runner.closeConversation).not.toHaveBeenCalled();
  });

  it("synthetic exemption disabled: even the configured UUID is refused while paused", async () => {
    const EXEMPT = "0b8f6f1e-3c1d-4a53-9a55-5b6f7c8d9e01";
    const OTHER = "1c9a7a2f-4d2e-4b64-8b66-6c7a8d9e0f12";
    setPaused(true);
    process.env.QUIET_WINDOW_EXEMPT_USER_ID = EXEMPT;
    try {
      __setCcRunnerForTests(stubRunner({ warm: false }));
      const sendExempt = vi.fn().mockReturnValue(true);
      await dispatchSoleurGo(args(sendExempt, EXEMPT));
      expect(errorFrames(sendExempt).filter((e) => e.message === QUIET_WINDOW_MESSAGE)).toHaveLength(1);

      __setCcRunnerForTests(stubRunner({ warm: false }));
      const sendOther = vi.fn().mockReturnValue(true);
      await dispatchSoleurGo(args(sendOther, OTHER));
      expect(errorFrames(sendOther).filter((e) => e.message === QUIET_WINDOW_MESSAGE)).toHaveLength(1);
    } finally {
      delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
    }
  });

  it("authoritative paused:false + cold: sessions allowed", async () => {
    setPaused(false);
    const runner = stubRunner({ warm: false });
    __setCcRunnerForTests(runner);

    await dispatchSoleurGo(args(vi.fn().mockReturnValue(true)));

    expect(runner.dispatch).toHaveBeenCalledTimes(1);
  });

  it("activeCcQueryCount is a bare integer: 0 with no runner, the runner's live-Query count otherwise", () => {
    expect(activeCcQueryCount()).toBe(0);
    __setCcRunnerForTests(stubRunner({ warm: true }));
    expect(activeCcQueryCount()).toBe(1);
    __setCcRunnerForTests(stubRunner({ warm: false }));
    expect(activeCcQueryCount()).toBe(0);
  });
});
