import { describe, it, expect, vi, beforeEach } from "vitest";

// #5394 — Concierge dispatch readiness gate, dispatch-catch behavior.
//
// The factory-throw seam (a `cloning`/`error` repo throws RepoNotReadyError
// BEFORE ensureWorkspaceRepoCloned / query()) is proven in
// cc-dispatcher-real-factory.test.ts. THIS file pins what the dispatch catch
// does with that thrown error: route an honest client message, preserve a
// resumable session (the branch sits ABOVE the generic `session_id`-clearing
// `else`), and SKIP the Sentry mirror (an expected transient state, not an
// incident). The runner is stubbed via `__setCcRunnerForTests` so the error is
// injected at the dispatch boundary — same seam cc-dispatcher.test.ts T19 uses
// for the KeyInvalidError mapping.

const {
  mockReportSilentFallback,
  mockMirrorP0Deduped,
  mockLogInfo,
  mockLogWarn,
  mockFetchUserWorkspacePath,
  mockMessagesInsert,
  mockUpdateConversationFor,
  mockAssertActiveWorkspaceBound,
  mockReprovisionWorkspaceOnDispatch,
  mockResolveEffectiveInstallationId,
  mockResolveBrokerPosture,
  mockStartBrokerChain,
} = vi.hoisted(() => ({
  mockReportSilentFallback: vi.fn(),
  mockMirrorP0Deduped: vi.fn(),
  mockLogInfo: vi.fn(),
  mockLogWarn: vi.fn(),
  mockFetchUserWorkspacePath: vi.fn(),
  mockMessagesInsert: vi.fn().mockResolvedValue({ error: null }),
  mockUpdateConversationFor: vi.fn().mockResolvedValue({ ok: true }),
  mockAssertActiveWorkspaceBound: vi.fn(),
  mockReprovisionWorkspaceOnDispatch: vi.fn(),
  mockResolveEffectiveInstallationId: vi.fn(),
  mockResolveBrokerPosture: vi.fn(),
  mockStartBrokerChain: vi.fn(),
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
  reprovisionWorkspaceOnDispatch: mockReprovisionWorkspaceOnDispatch,
}));
vi.mock("@/server/cc-effective-installation", () => ({
  resolveEffectiveInstallationId: mockResolveEffectiveInstallationId,
}));
vi.mock("@/server/credential-broker/b1-seam", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/credential-broker/b1-seam")>()),
  resolveBrokerPosture: mockResolveBrokerPosture,
  startBrokerChain: mockStartBrokerChain,
}));
vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: mockAssertActiveWorkspaceBound,
}));

vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, error: vi.fn(), warn: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockLogWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

import {
  dispatchSoleurGo,
  __setCcRunnerForTests,
  __resetDispatcherForTests,
} from "@/server/cc-dispatcher";
import { RepoNotReadyError } from "@/server/repo-readiness";
import { WorkspaceNotReadyError } from "@/server/workspace-not-ready";
import { parseWSMessage } from "@/lib/ws-zod-schemas";
import { AgentSessionsPausedError } from "@/server/agent-shim-enforcement";
import { InstallationNotBoundSessionError } from "@/server/workspace-binding-gate";
import { INSTALLATION_NOT_BOUND_SESSION_MESSAGE } from "@/server/github/installation-errors";

type WsError = { type?: string; message?: string; errorCode?: string };

function stubRunnerThrowing(err: unknown) {
  return {
    dispatch: vi.fn(async () => {
      throw err;
    }),
    hasActiveQuery: () => false,
    activeQueriesSize: () => 0,
    reapIdle: () => 0,
    closeConversation: () => {},
    respondToToolUse: () => false,
    notifyAwaitingUser: () => {},
    // biome-ignore lint/suspicious/noExplicitAny: minimal stub
  } as any;
}

function errorFrames(sendToClient: ReturnType<typeof vi.fn>): WsError[] {
  return sendToClient.mock.calls
    .map(([, msg]) => msg as WsError)
    .filter((m) => m && typeof m === "object" && m.type === "error");
}

function dispatchMirrorCalls() {
  return mockReportSilentFallback.mock.calls.filter(
    ([, ctx]) =>
      (ctx as { feature?: string; op?: string })?.feature === "cc-dispatcher" &&
      (ctx as { op?: string })?.op === "dispatch",
  );
}

describe("cc-dispatcher repo-readiness gate — dispatch catch (#5394)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockAssertActiveWorkspaceBound.mockReset();
    mockAssertActiveWorkspaceBound.mockResolvedValue(undefined);
    mockReprovisionWorkspaceOnDispatch.mockReset();
    mockReprovisionWorkspaceOnDispatch.mockResolvedValue("ok");
    mockResolveEffectiveInstallationId.mockReset();
    mockResolveEffectiveInstallationId.mockImplementation(
      async ({ installationId }: { installationId: number | null }) => installationId,
    );
    mockResolveBrokerPosture.mockReset();
    mockResolveBrokerPosture.mockResolvedValue({ kind: "off" });
    mockStartBrokerChain.mockReset();
    mockStartBrokerChain.mockResolvedValue(null);
    __resetDispatcherForTests();
    mockFetchUserWorkspacePath.mockResolvedValue("/tmp/ws-repo-gate");
    mockMessagesInsert.mockResolvedValue({ error: null });
    mockUpdateConversationFor.mockResolvedValue({ ok: true });
  });

  it("cloning → client error with the cloning message and NO errorCode", async () => {
    __setCcRunnerForTests(
      stubRunnerThrowing(
        new RepoNotReadyError(
          "cloning",
          "Your repository is still being set up — it'll be ready in a moment. Send your message again then.",
        ),
      ),
    );
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-cloning",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    const errs = errorFrames(sendToClient);
    expect(errs).toHaveLength(1);
    expect(errs[0].message).toContain("still being set up");
    expect(errs[0].errorCode).toBeUndefined();
  });

  // Below WARN the log shipper drops the line, and an unanswered message would leave no trace off the host.
  it.each([
    ["old-copy", { kind: "old-copy" } as const, true],
    ["changed-elsewhere", { kind: "changed-elsewhere", workspaceId: "ws-1" } as const, true],
    ["db-error", { kind: "db-error" } as const, false],
  ])("%s: the refusal is logged as a warning without an error object: %s", async (kind, state, warns) => {
    __setCcRunnerForTests(stubRunnerThrowing(new WorkspaceNotReadyError(state)));
    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-level",
      conversationId: "conv-level",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: vi.fn().mockReturnValue(true),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });
    const lines = (log: typeof mockLogWarn) =>
      log.mock.calls.map((c) => c[0]).filter((f) => f?.op === "workspace-not-ready-gate" && f.kind === kind);
    expect([lines(mockLogWarn).length, lines(mockLogInfo).length]).toEqual(warns ? [1, 0] : [0, 1]);
    expect([...lines(mockLogWarn), ...lines(mockLogInfo)][0]).not.toHaveProperty("err");
  });

  it("error → client error carries errorCode=repo_setup_failed + reconnect copy", async () => {
    __setCcRunnerForTests(
      stubRunnerThrowing(
        new RepoNotReadyError(
          "error",
          "Repository setup failed: boom. Reconnect in Settings → Repository.",
          "repo_setup_failed",
        ),
      ),
    );
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-error",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    const errs = errorFrames(sendToClient);
    expect(errs).toHaveLength(1);
    expect(errs[0].errorCode).toBe("repo_setup_failed");
    expect(errs[0].message).toContain("Reconnect in Settings → Repository");
  });

  it("RepoNotReadyError → ZERO Sentry mirror calls (expected transient state, not an incident)", async () => {
    __setCcRunnerForTests(
      stubRunnerThrowing(new RepoNotReadyError("cloning", "still setting up")),
    );

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-no-mirror",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: vi.fn().mockReturnValue(true),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    expect(dispatchMirrorCalls()).toHaveLength(0);
    // A structured breadcrumb keeps the rate observable WITHOUT Sentry noise.
    const breadcrumbs = mockLogInfo.mock.calls.filter(
      ([, msg]) => msg === "repo-readiness gate: blocked dispatch (repo not ready)",
    );
    expect(breadcrumbs).toHaveLength(1);
    // Breadcrumb payload is observable + PII-free (hashed user id, no raw id).
    expect(breadcrumbs[0][0]).toMatchObject({ code: "cloning" });
    expect(breadcrumbs[0][0]).not.toHaveProperty("userId");
  });

  it("positive control: a generic runner error DOES mirror to Sentry (proves the skip is RepoNotReadyError-specific)", async () => {
    __setCcRunnerForTests(stubRunnerThrowing(new Error("router exploded")));

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-generic",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: vi.fn().mockReturnValue(true),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    expect(dispatchMirrorCalls()).toHaveLength(1);
  });

  it("session survival: RepoNotReadyError does NOT clear a resumable session_id", async () => {
    __setCcRunnerForTests(
      stubRunnerThrowing(new RepoNotReadyError("cloning", "still setting up")),
    );
    const onSessionIdPersisted = vi.fn();

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-survive",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: vi.fn().mockReturnValue(true),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
      sessionId: "sess-123",
      onSessionIdPersisted,
    });

    // The branch sits ABOVE the generic `else` that calls
    // onSessionIdPersisted(null) — a transient cloning block must not nuke a
    // resumable session.
    expect(onSessionIdPersisted).not.toHaveBeenCalledWith(null);
  });

  it("a paused-sessions refusal: its own copy, the saved session survives, no second report", async () => {
    __setCcRunnerForTests(stubRunnerThrowing(new AgentSessionsPausedError("extra_dir")));
    const onSessionIdPersisted = vi.fn();
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-paused",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
      sessionId: "sess-123",
      onSessionIdPersisted,
    });

    expect(errorFrames(sendToClient)).toEqual([
      {
        type: "error",
        message:
          "Agent sessions are paused because of a problem on our side. No agent ran, and your work is safe. Please try again later.",
        errorCode: "agent_sessions_paused",
      },
    ]);
    // The browser drops a frame its schema rejects, so the frame as sent must parse.
    expect(parseWSMessage(errorFrames(sendToClient)[0])).toMatchObject({ ok: true });
    expect(onSessionIdPersisted).not.toHaveBeenCalledWith(null);
    expect(dispatchMirrorCalls()).toHaveLength(0);
    // The conversation is closed as failed, and only if no other writer has moved it on.
    expect(mockUpdateConversationFor.mock.calls.filter(([, , patch]) => (patch as { status?: string }).status === "failed")).toEqual([
      ["u-paused", "conv-1", { status: "failed" }, expect.objectContaining({ onlyIfStatusIn: ["active"] })],
    ]);
    // The log row the runbook reads to count refusals (`agent-sessions-paused-gate`): the fault, and no raw user id.
    const rows = mockLogWarn.mock.calls.filter(([o]) => (o as { op?: string })?.op === "agent-sessions-paused-gate");
    expect(rows).toHaveLength(1);
    expect(rows[0][0]).toMatchObject({ check: "extra_dir", conversationId: "conv-1" });
    expect(JSON.stringify(rows[0])).not.toContain("u-paused");
  });

  it("negative control: a generic error DOES clear the session_id (proves survival is RepoNotReadyError-specific)", async () => {
    // A plain Error falls through to the generic `else` which clears session_id.
    __setCcRunnerForTests(stubRunnerThrowing(new Error("router exploded")));
    const onSessionIdPersisted = vi.fn();

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-clears",
      conversationId: "conv-1",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: vi.fn().mockReturnValue(true),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
      sessionId: "sess-123",
      onSessionIdPersisted,
    });

    expect(onSessionIdPersisted).toHaveBeenCalledWith(null);
  });

  it.each([
    ["normal cold", () => {}],
    [
      "broker-on",
      () => mockResolveBrokerPosture.mockResolvedValue({ kind: "admitted", admission: {} }),
    ],
    ["null-effective-id", () => mockResolveEffectiveInstallationId.mockResolvedValue(null)],
  ])("T38: %s refuses before its downstream factory arm", async (_label, arrange) => {
    arrange();
    const runner = stubRunnerThrowing(new Error("dispatch must not run"));
    __setCcRunnerForTests(runner);
    mockAssertActiveWorkspaceBound.mockRejectedValue(
      new InstallationNotBoundSessionError(),
    );
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-unbound-arm",
      conversationId: "conv-unbound-arm",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    expect(runner.dispatch).not.toHaveBeenCalled();
    expect(mockReprovisionWorkspaceOnDispatch).not.toHaveBeenCalled();
    expect(mockResolveEffectiveInstallationId).not.toHaveBeenCalled();
    expect(mockResolveBrokerPosture).not.toHaveBeenCalled();
    expect(mockStartBrokerChain).not.toHaveBeenCalled();
    expect(errorFrames(sendToClient)).toEqual([
      { type: "error", message: INSTALLATION_NOT_BOUND_SESSION_MESSAGE },
    ]);
  });

  it("T38: an unbound warm turn closes its query and never dispatches or mirrors generically", async () => {
    const runner = stubRunnerThrowing(new Error("dispatch must not run"));
    runner.hasActiveQuery = () => true;
    runner.closeConversation = vi.fn();
    __setCcRunnerForTests(runner);
    mockAssertActiveWorkspaceBound.mockRejectedValue(
      new InstallationNotBoundSessionError(),
    );
    const sendToClient = vi.fn().mockReturnValue(true);

    await dispatchSoleurGo({
      persona: "command_center",
      userId: "u-unbound-warm",
      conversationId: "conv-warm-unbound",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient,
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    expect(runner.dispatch).not.toHaveBeenCalled();
    expect(mockReprovisionWorkspaceOnDispatch).not.toHaveBeenCalled();
    expect(runner.closeConversation).toHaveBeenCalledWith(
      "conv-warm-unbound",
      "installation-not-bound",
    );
    expect(errorFrames(sendToClient)).toEqual([
      { type: "error", message: INSTALLATION_NOT_BOUND_SESSION_MESSAGE },
    ]);
    // The stub runner seam emits its own getSoleurGoRunner identity warning;
    // only dispatch/binding operations are relevant to this refusal contract.
    expect(
      mockReportSilentFallback.mock.calls.filter(([, ctx]) =>
        ["dispatch", "session-binding-gate"].includes(
          (ctx as { op?: string }).op ?? "",
        ),
      ),
    ).toEqual([]);
    expect(mockMirrorP0Deduped).not.toHaveBeenCalled();
  });

  it("T38: support persona is exempt from the repository binding gate", async () => {
    const runner = stubRunnerThrowing(new Error("router exploded"));
    __setCcRunnerForTests(runner);
    mockAssertActiveWorkspaceBound.mockRejectedValue(
      new InstallationNotBoundSessionError(),
    );

    await dispatchSoleurGo({
      persona: "support",
      userId: "u-support",
      conversationId: "conv-support",
      userMessage: "hi",
      currentRouting: { kind: "soleur_go_pending" },
      sendToClient: vi.fn().mockReturnValue(true),
      persistActiveWorkflow: vi.fn().mockResolvedValue(undefined),
    });

    expect(mockAssertActiveWorkspaceBound).not.toHaveBeenCalled();
    expect(runner.dispatch).toHaveBeenCalled();
  });
});
