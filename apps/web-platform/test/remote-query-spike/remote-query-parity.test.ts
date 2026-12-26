/**
 * Stage 0 Spike S4 (#9846) — Differential Parity, Collapsed Approvals + Latency Benchmark,
 * Crash Equivalence + Gate Cancellation, Error Fidelity, Claim Auth, mTLS Negative Controls,
 * Drain/SIGTERM Teardown, & SDK Hygiene (T-I1..T-I4, T-U2).
 *
 * Runs over BOTH `SocketpairTransport` (inherited fd-3 anonymous socketpair) and
 * `FramedMtlsTransport` (TLS 1.3 mutual-TLS with dual ephemeral ECDSA P-256 roots).
 */
import type { Query, SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import tls from "node:tls";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/server/revocation-emit", () => ({
  lookupRevocationStatusSafe: vi.fn(async () => ({
    reason: "synthetic_jti_revoked",
    deniedAt: "2026-12-26T00:00:00.000Z",
  })),
}));

import { RuntimeAuthError } from "@/lib/supabase/tenant";
import { tapAgentAuthFailure } from "@/server/agent-auth-failure";
import { SDK_STALE_RESUME_SESSION_ID } from "@/server/claude-error-signatures";
import { mintLeaf, mintRoot } from "@/server/egress-chain/x509";
import {
  createSoleurGoRunner,
  type DispatchEvents,
  type QueryFactoryArgs,
  type WorkflowEnd,
} from "@/server/soleur-go-runner";
import {
  buildAuthFailureMessages,
  buildTurn1Messages,
  buildTurn2Messages,
  SYNTHETIC_CONVERSATION_ID,
  SYNTHETIC_SESSION_ID,
  SYNTHETIC_USER_ID,
  SYNTHETIC_WORKSPACE_ID,
} from "./fixtures/recorded-sdk-stream";
import {
  INITIAL_CREDIT_BYTES,
  INITIAL_CREDIT_FRAMES,
  ProtocolFrameError,
  RemoteQueryCliExitError,
  RemoteQueryUnsupportedMethodError,
  type FatalFrame,
  type RemoteQueryInitPayload,
} from "./protocol";
import {
  createRemoteQuery,
  type RemoteQueryApprovalHooks,
  type RemoteQueryHandle,
} from "./remote-query";
import {
  mintEphemeralMtlsBundle,
  spawnFramedMtlsWorker,
  spawnSocketpairWorker,
  type SpawnedTransportSession,
} from "./transports";

type TransportKind = "socketpair" | "mtls";

interface RecordedDispatchEvents {
  texts: string[];
  toolUses: Array<{ name: string; input: Record<string, unknown>; toolUseId: string }>;
  toolResults: Array<{ toolUseId: string; command: string; output: string; isError?: boolean }>;
  toolProgress: Array<{ toolUseId: string; toolName: string; elapsedSeconds: number }>;
  results: Array<{
    totalCostUsd: number;
    usage: {
      input_tokens: number;
      output_tokens: number;
      cache_read_input_tokens: number;
      cache_creation_input_tokens: number;
    };
  }>;
  turnEnds: Array<{ authFailure?: boolean } | undefined>;
  authFailures: unknown[];
  sessionIds: string[];
  workflows: string[];
  workflowEnds: WorkflowEnd[];
  staleResumes: Array<{ deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }>;
}

function createEventRecorder(): {
  recorded: RecordedDispatchEvents;
  events: DispatchEvents;
  waitForTurnEnd: () => Promise<void>;
  waitForWorkflowEnd: () => Promise<WorkflowEnd>;
  waitForStaleResume: () => Promise<{ deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }>;
} {
  const recorded: RecordedDispatchEvents = {
    texts: [],
    toolUses: [],
    toolResults: [],
    toolProgress: [],
    results: [],
    turnEnds: [],
    authFailures: [],
    sessionIds: [],
    workflows: [],
    workflowEnds: [],
    staleResumes: [],
  };
  let turnEndResolve: (() => void) | null = null;
  let workflowEndResolve: ((end: WorkflowEnd) => void) | null = null;
  let staleResumeResolve:
    | ((info: { deadSessionId: string; lastBlockKind: "text" | "tool_use" | null }) => void)
    | null = null;

  const events: DispatchEvents = {
    onText: (text) => recorded.texts.push(text),
    onToolUse: (block) => recorded.toolUses.push(block),
    onToolResult: (block) => recorded.toolResults.push(block),
    onToolProgress: (block) => recorded.toolProgress.push(block),
    onResult: (res) => recorded.results.push(res),
    onTextTurnEnd: (turn) => {
      recorded.turnEnds.push(turn);
      turnEndResolve?.();
      turnEndResolve = null;
    },
    onAgentAuthFailure: (frame) => recorded.authFailures.push(frame),
    onSessionIdCaptured: (sid) => recorded.sessionIds.push(sid),
    onWorkflowDetected: (wf) => recorded.workflows.push(wf),
    onWorkflowEnded: (end) => {
      recorded.workflowEnds.push(end);
      workflowEndResolve?.(end);
      workflowEndResolve = null;
    },
    onStaleResume: (info) => {
      recorded.staleResumes.push(info);
      staleResumeResolve?.(info);
      staleResumeResolve = null;
    },
  };

  return {
    recorded,
    events,
    waitForTurnEnd: () =>
      recorded.turnEnds.length > 0
        ? Promise.resolve()
        : new Promise<void>((resolve) => {
            turnEndResolve = resolve;
          }),
    waitForWorkflowEnd: () =>
      recorded.workflowEnds.length > 0
        ? Promise.resolve(recorded.workflowEnds[recorded.workflowEnds.length - 1])
        : new Promise<WorkflowEnd>((resolve) => {
            workflowEndResolve = resolve;
          }),
    waitForStaleResume: () =>
      recorded.staleResumes.length > 0
        ? Promise.resolve(recorded.staleResumes[0])
        : new Promise((resolve) => {
            staleResumeResolve = resolve;
          }),
  };
}

function buildBaseInit(overrides?: Partial<RemoteQueryInitPayload>): RemoteQueryInitPayload {
  return {
    sessionId: SYNTHETIC_SESSION_ID,
    conversationId: SYNTHETIC_CONVERSATION_ID,
    persona: "command_center",
    workspaceId: SYNTHETIC_WORKSPACE_ID,
    resolvedCwd: "/workspaces/s4-synthetic",
    systemPrompt: "Synthetic S4 system prompt",
    credentialHandle: "s4-cred-handle-001",
    authScheme: "api_key",
    bashAutonomous: false,
    autonomousAckAtMs: null,
    sdkHygiene: {
      settingSources: [],
      claudeConfigDir: "/var/lib/soleur/claude-config/s4-synthetic",
      disableAutoMemory: "1",
      fineGrainedToolStreaming: "1",
      byteStreamIdleTimeoutMs: "180000",
      allowedTools: ["Read", "Bash", "AskUserQuestion"],
      disallowedTools: [],
    },
    initialCreditFrames: INITIAL_CREDIT_FRAMES,
    initialCreditBytes: INITIAL_CREDIT_BYTES,
    ...overrides,
  };
}

function mapSpikeFatalError(fatal: FatalFrame, init: RemoteQueryInitPayload): Error {
  if (fatal.code === "runtime_auth_denied_jti") {
    return new RuntimeAuthError("denied_jti", fatal.message);
  }
  if (fatal.code === "stale_resume" && init.resumeSessionId) {
    return new Error(`${SDK_STALE_RESUME_SESSION_ID}: ${fatal.message}`);
  }
  return new RemoteQueryCliExitError(`Executor fatal (${fatal.code}): ${fatal.message}`);
}

/**
 * In-process Query oracle for differential parity (mirrors `createRemoteQuery` surface).
 */
function createInProcessOracleQuery(turns: SDKMessage[][], prompt: QueryFactoryArgs["prompt"]): Query {
  let closed = false;
  const unsupported = (name: string) => async (): Promise<never> => {
    throw new RemoteQueryUnsupportedMethodError(name);
  };

  async function* run(): AsyncGenerator<SDKMessage, void> {
    let idx = 0;
    for await (const _userMsg of prompt) {
      void _userMsg;
      if (closed) return;
      const batch = turns[idx] ?? [];
      idx += 1;
      for (const msg of batch) {
        if (closed) return;
        yield msg;
      }
    }
  }

  return Object.assign(run(), {
    interrupt: unsupported("interrupt"),
    setPermissionMode: unsupported("setPermissionMode"),
    setMcpPermissionModeOverride: unsupported("setMcpPermissionModeOverride"),
    setModel: unsupported("setModel"),
    setMaxThinkingTokens: unsupported("setMaxThinkingTokens"),
    applyFlagSettings: unsupported("applyFlagSettings"),
    updateSettings: unsupported("updateSettings"),
    initializationResult: unsupported("initializationResult"),
    reinitialize: unsupported("reinitialize"),
    supportedCommands: unsupported("supportedCommands"),
    supportedModels: unsupported("supportedModels"),
    supportedAgents: unsupported("supportedAgents"),
    mcpServerStatus: unsupported("mcpServerStatus"),
    getContextUsage: unsupported("getContextUsage"),
    usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET: unsupported("usage"),
    readFile: unsupported("readFile"),
    reloadPlugins: unsupported("reloadPlugins"),
    reloadSkills: unsupported("reloadSkills"),
    reloadOutputStyles: unsupported("reloadOutputStyles"),
    accountInfo: unsupported("accountInfo"),
    rewindFiles: unsupported("rewindFiles"),
    seedReadState: unsupported("seedReadState"),
    reconnectMcpServer: unsupported("reconnectMcpServer"),
    toggleMcpServer: unsupported("toggleMcpServer"),
    readMcpResource: unsupported("readMcpResource"),
    setMcpServers: unsupported("setMcpServers"),
    streamInput: unsupported("streamInput"),
    stopTask: unsupported("stopTask"),
    backgroundTasks: unsupported("backgroundTasks"),
    close: () => {
      closed = true;
    },
  }) satisfies Query;
}

function percentile(sorted: readonly number[], p: number): number {
  if (sorted.length === 0) return 0;
  const idx = Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1);
  return sorted[Math.max(0, idx)];
}

async function spawnTransport(kind: TransportKind, opts?: { secret?: string; idleTimeoutMs?: number }): Promise<SpawnedTransportSession> {
  return kind === "socketpair" ? await spawnSocketpairWorker(opts) : await spawnFramedMtlsWorker(opts);
}

const activeSessions: SpawnedTransportSession[] = [];
afterEach(() => {
  while (activeSessions.length > 0) {
    const s = activeSessions.pop();
    s?.cleanup();
  }
});

describe.each<TransportKind>(["socketpair", "mtls"])("S4 RemoteQuery over %s transport", (transportKind) => {
  it("T-I1 & T-I1b: achieves 100% multi-turn DispatchEvents parity vs in-process oracle, supports respondToToolUse and tapAgentAuthFailure", async () => {
    const turn1 = buildTurn1Messages();
    const turn2 = buildTurn2Messages();

    // 1. Run in-process oracle through real createSoleurGoRunner.
    const oracleRunner = createSoleurGoRunner({
      queryFactory: (args) => createInProcessOracleQuery([turn1, turn2], args.prompt),
    });
    const oracleRec1 = createEventRecorder();
    const oracleRes1 = await oracleRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 1 check",
      currentRouting: { kind: "soleur_go_pending" },
      events: oracleRec1.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await oracleRec1.waitForTurnEnd();

    const oracleRec2 = createEventRecorder();
    const oracleRes2 = await oracleRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 2 warm reuse",
      currentRouting: { kind: "soleur_go_pending" },
      events: oracleRec2.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await oracleRec2.waitForTurnEnd();
    oracleRunner.closeConversation(SYNTHETIC_CONVERSATION_ID);

    // 2. Run RemoteQuery through real createSoleurGoRunner with tapAgentAuthFailure wrapped in-place.
    const observedByTap: unknown[] = [];
    let capturedHandle: RemoteQueryHandle | null = null;
    const remoteRunner = createSoleurGoRunner({
      queryFactory: async (args) => {
        const session = await spawnTransport(transportKind);
        activeSessions.push(session);
        const handle = await createRemoteQuery({
          transport: session.transport,
          secret: session.secret,
          init: buildBaseInit({
            scenario: "replay",
            scenarioConfig: { turns: [turn1, turn2] },
          }),
          prompt: args.prompt,
          mapFatalError: mapSpikeFatalError,
        });
        capturedHandle = handle;
        // Verify tapAgentAuthFailure wraps RemoteQuery in-place (non-frozen, configurable Symbol.asyncIterator).
        return tapAgentAuthFailure(handle.query, {
          observe: (m) => {
            observedByTap.push(m);
          },
        });
      },
    });

    const remoteRec1 = createEventRecorder();
    const remoteRes1 = await remoteRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 1 check",
      currentRouting: { kind: "soleur_go_pending" },
      events: remoteRec1.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await remoteRec1.waitForTurnEnd();

    const remoteRec2 = createEventRecorder();
    const remoteRes2 = await remoteRunner.dispatch({
      conversationId: SYNTHETIC_CONVERSATION_ID,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Run turn 2 warm reuse",
      currentRouting: { kind: "soleur_go_pending" },
      events: remoteRec2.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await remoteRec2.waitForTurnEnd();

    // Orderly close resolves cleanly (no spurious internal_error).
    remoteRunner.closeConversation(SYNTHETIC_CONVERSATION_ID);
    await (capturedHandle as RemoteQueryHandle | null)?.waitForClosed();

    expect(remoteRes1.queryReused).toBe(false);
    expect(remoteRes2.queryReused).toBe(true);
    expect(remoteRes1.queryReused).toBe(oracleRes1.queryReused);
    expect(remoteRes2.queryReused).toBe(oracleRes2.queryReused);

    // 100% exact structural DispatchEvents equality on both turns!
    expect(remoteRec1.recorded).toEqual(oracleRec1.recorded);
    expect(remoteRec2.recorded).toEqual(oracleRec2.recorded);
    expect(remoteRec1.recorded.workflowEnds).toHaveLength(0);
    expect(remoteRec2.recorded.workflowEnds).toHaveLength(0);

    // system:init passed through to tapAgentAuthFailure.
    expect(observedByTap.some((m) => (m as { type?: string; subtype?: string }).type === "system" && (m as { subtype?: string }).subtype === "init")).toBe(true);

    // Verify SDK hygiene verified by executor-query.ts.
    const rf = (capturedHandle as RemoteQueryHandle | null)?.readyFrame;
    expect(rf?.hygieneVerified).toMatchObject({
      settingSourcesCount: 0,
      disableAutoMemory: "1",
      fineGrainedToolStreaming: "1",
      byteStreamIdleTimeoutMs: "180000",
      cwd: "/workspaces/s4-synthetic",
    });

    // Verify unsupported SDK method throws typed error cleanly.
    const verifiedHandle = capturedHandle as RemoteQueryHandle | null;
    expect(verifiedHandle).not.toBeNull();
    if (verifiedHandle !== null) {
      await expect(verifiedHandle.query.setModel("claude-sonnet-4-6")).rejects.toThrow(
        RemoteQueryUnsupportedMethodError,
      );
    }
  });

  it("T-I1b: preserves auth-failure rewrite parity and respondToToolUse delivery", async () => {
    const turn1 = buildTurn1Messages();
    const authMsgs = buildAuthFailureMessages();
    const authOracleRunner = createSoleurGoRunner({
      queryFactory: (args) => createInProcessOracleQuery([authMsgs], args.prompt),
    });
    const authOracleRec = createEventRecorder();
    await authOracleRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-auth`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Trigger auth check",
      currentRouting: { kind: "soleur_go_pending" },
      events: authOracleRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await authOracleRec.waitForTurnEnd();
    authOracleRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-auth`);

    const authRemoteRunner = createSoleurGoRunner({
      queryFactory: async (args) => {
        const session = await spawnTransport(transportKind);
        activeSessions.push(session);
        const handle = await createRemoteQuery({
          transport: session.transport,
          secret: session.secret,
          init: buildBaseInit({
            conversationId: `${SYNTHETIC_CONVERSATION_ID}-auth`,
            scenario: "replay",
            scenarioConfig: { turns: [authMsgs] },
          }),
          prompt: args.prompt,
          mapFatalError: mapSpikeFatalError,
        });
        return handle.query;
      },
    });
    const authRemoteRec = createEventRecorder();
    await authRemoteRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-auth`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Trigger auth check",
      currentRouting: { kind: "soleur_go_pending" },
      events: authRemoteRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await authRemoteRec.waitForTurnEnd();
    authRemoteRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-auth`);
    expect(authRemoteRec.recorded).toEqual(authOracleRec.recorded);

    // respondToToolUse delivers tool_result over the prompt pump to executor.
    const toolRunner = createSoleurGoRunner({
      queryFactory: async (args) => {
        const session = await spawnTransport(transportKind);
        activeSessions.push(session);
        const handle = await createRemoteQuery({
          transport: session.transport,
          secret: session.secret,
          init: buildBaseInit({
            conversationId: `${SYNTHETIC_CONVERSATION_ID}-tool`,
            scenario: "tool_use_echo",
            scenarioConfig: { turns: [turn1] },
          }),
          prompt: args.prompt,
        });
        return handle.query;
      },
    });
    const toolRec = createEventRecorder();
    await toolRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-tool`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "Start tool use",
      currentRouting: { kind: "soleur_go_pending" },
      events: toolRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await toolRec.waitForTurnEnd();
    const sentToolResult = toolRunner.respondToToolUse({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-tool`,
      toolUseId: "toolu_s4_ask_1",
      content: "User selected option A",
    });
    expect(sentToolResult).toBe(true);
    await vi.waitFor(() => {
      expect(toolRec.recorded.texts.some((t) => t.includes("echo:tool_result_ok"))).toBe(true);
    });
    toolRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-tool`);
  });

  it("T-I2 & T-I2b: collapses approvals (cache, 2-gate ref-count, single-flight disclosure, cancel, egress_state) and meets latency gate over 100 round trips", async () => {
    // Part A: Semantic approval invariants.
    const session = await spawnTransport(transportKind);
    activeSessions.push(session);

    const awaitingTransitions: boolean[] = [];
    const seenRequests: string[] = [];
    const cancelledRequests: string[] = [];
    let verifyAckCalls = 0;
    let concurrentSeen = 0;
    let releaseConcurrent: (() => void) | null = null;
    const bothConcurrentArrived = new Promise<void>((resolve) => {
      releaseConcurrent = resolve;
    });

    const approvalHooks: RemoteQueryApprovalHooks = {
      onAwaitingUserChange: (awaiting) => awaitingTransitions.push(awaiting),
      onApprovalCancelled: (reqId) => cancelledRequests.push(reqId),
      verifyAutonomousAck: async () => {
        verifyAckCalls += 1;
        return Date.now();
      },
      handleApprovalRequest: async ({ request, signal }) => {
        seenRequests.push(`${request.kind}:${request.requestId}`);
        if (request.requestId === "req-bash-1") {
          return { decision: "allow", selectedOption: "Allow prefix", grantPrefix: "git status" };
        }
        if (request.requestId.startsWith("req-concurrent-")) {
          concurrentSeen += 1;
          if (concurrentSeen === 2) {
            releaseConcurrent?.();
          } else {
            await bothConcurrentArrived;
          }
          return { decision: "allow" };
        }
        if (request.kind === "autonomous_disclosure") {
          return { decision: "allow", selectedOption: "Acknowledge & Continue" };
        }
        if (request.requestId === "req-cancel-1") {
          await new Promise<void>((_resolve, reject) => {
            signal.addEventListener("abort", () => reject(new Error("aborted")), { once: true });
          });
        }
        return { decision: "allow" };
      },
    };

    const promptQueue = (async function* () {
      yield {
        type: "user",
        message: { role: "user", content: "run approval flow" },
        parent_tool_use_id: null,
        session_id: SYNTHETIC_SESSION_ID,
      } as unknown as Parameters<typeof createRemoteQuery>[0]["prompt"] extends AsyncIterable<infer T> ? T : never;
      await new Promise((r) => setTimeout(r, 200));
    })();

    const handle = await createRemoteQuery({
      transport: session.transport,
      secret: session.secret,
      init: buildBaseInit({
        bashAutonomous: true,
        autonomousAckAtMs: null,
        scenario: "approval_flow",
        scenarioConfig: { mode: "cache_and_concurrent" },
      }),
      prompt: promptQueue,
      approvalHooks,
    });

    await handle.sendEgressState({ epoch: 7, chainLive: false, revoked: true, reason: "toggle_off" });

    let resultPayload: Record<string, unknown> | null = null;
    for await (const msg of handle.query) {
      if (msg.type === "result" && "result" in msg && typeof msg.result === "string") {
        resultPayload = JSON.parse(msg.result) as Record<string, unknown>;
        break;
      }
    }
    handle.query.close();
    await handle.waitForClosed();

    expect(resultPayload).not.toBeNull();
    expect(resultPayload?.cacheHit).toBe(true);
    expect(resultPayload?.c1).toBe("allow");
    expect(resultPayload?.c2).toBe("allow");
    expect(resultPayload?.a1).toBe("allow");
    expect(resultPayload?.a2).toBe("allow");
    expect(typeof resultPayload?.ackPostureMs).toBe("number");
    expect(resultPayload?.egressRevoked).toBe(true);
    expect(resultPayload?.egressEpoch).toBe(7);

    // Single-flight disclosure: 2 concurrent calls produced ONLY ONE autonomous_disclosure RPC!
    const disclosureRpcs = seenRequests.filter((r) => r.startsWith("autonomous_disclosure:"));
    expect(disclosureRpcs).toHaveLength(1);
    expect(verifyAckCalls).toBe(1);
    // Bash cache hit: only req-bash-1 crossed the wire.
    expect(seenRequests.filter((r) => r === "review:req-bash-1")).toHaveLength(1);
    // Cancel cleaned up cleanly.
    expect(cancelledRequests).toContain("req-cancel-1");
    // Ref-count toggled waiting_for_user -> active cleanly with balanced transitions.
    expect(awaitingTransitions[0]).toBe(true);
    expect(awaitingTransitions[awaitingTransitions.length - 1]).toBe(false);

    // Negative checks: executor sending forbidden ack_posture fails closed; duplicate requestId fails closed.
    const badAckSession = await spawnTransport(transportKind);
    activeSessions.push(badAckSession);
    const badAckHandle = await createRemoteQuery({
      transport: badAckSession.transport,
      secret: badAckSession.secret,
      init: buildBaseInit({
        scenario: "approval_flow",
        scenarioConfig: { mode: "send_forbidden_ack_posture" },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "bad ack" } } as never;
      })(),
    });
    await expect(async () => {
      for await (const _m of badAckHandle.query) {
        void _m;
      }
    }).rejects.toThrow(ProtocolFrameError);

    const dupSession = await spawnTransport(transportKind);
    activeSessions.push(dupSession);
    const dupHandle = await createRemoteQuery({
      transport: dupSession.transport,
      secret: dupSession.secret,
      init: buildBaseInit({
        scenario: "approval_flow",
        scenarioConfig: { mode: "duplicate_request_id" },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "dup req" } } as never;
      })(),
      approvalHooks: {
        handleApprovalRequest: async () => new Promise(() => undefined),
      },
    });
    await expect(async () => {
      for await (const _m of dupHandle.query) {
        void _m;
      }
    }).rejects.toThrow(/Duplicate approval requestId/);
  });

  it("T-I2b: meets ADR-355 T1 approval round-trip latency gate over 100 round trips", async () => {
    const benchSession = await spawnTransport(transportKind);
    activeSessions.push(benchSession);
    const roundTrips = 100;

    const benchHandle = await createRemoteQuery({
      transport: benchSession.transport,
      secret: benchSession.secret,
      init: buildBaseInit({
        scenario: "approval_flow",
        scenarioConfig: { mode: "benchmark", roundTrips },
      }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "run bench" } } as never;
      })(),
      approvalHooks: {
        handleApprovalRequest: async () => ({ decision: "allow" }),
      },
    });

    let latenciesMs: number[] = [];
    for await (const msg of benchHandle.query) {
      if (msg.type === "result" && "result" in msg && typeof msg.result === "string") {
        const parsed = JSON.parse(msg.result) as { count: number; latenciesMs: number[] };
        latenciesMs = parsed.latenciesMs;
        break;
      }
    }
    benchHandle.query.close();
    await benchHandle.waitForClosed();

    const sorted = [...latenciesMs].sort((a, b) => a - b);
    const p50 = percentile(sorted, 50);
    const p95 = percentile(sorted, 95);
    const max = sorted[sorted.length - 1] ?? 0;

    console.info(
      "S4_BENCHMARK_JSON:",
      JSON.stringify({
        metric: "approval_round_trip",
        transport: transportKind,
        samples: sorted.length,
        p50Ms: Number(p50.toFixed(3)),
        p95Ms: Number(p95.toFixed(3)),
        maxMs: Number(max.toFixed(3)),
      }),
    );

    expect(sorted.length).toBe(roundTrips);
    const p95Cap = transportKind === "socketpair" ? 15 : 30;
    const maxCap = transportKind === "socketpair" ? 50 : 100;
    expect(p95).toBeLessThanOrEqual(p95Cap);
    expect(max).toBeLessThanOrEqual(maxCap);
  });

  it("T-I3 & T-I3b: maps SIGKILL/EOF/unsolicited-SIGTERM to CLI-exit throw, cancels 100% pending gates <= 500ms, preserves stale_resume & denied_jti", async () => {
    // 1. SIGKILL mid-approval -> CLI-exit throw + 100% pending gate cancel <= 500 ms + 0 leaked timers.
    const cancelLatenciesMs: number[] = [];
    for (const killMode of ["SIGKILL", "SIGTERM", "EOF"] as const) {
      const session = await spawnTransport(transportKind);
      activeSessions.push(session);

      let pendingArrived = 0;
      let allArrivedResolve: (() => void) | null = null;
      const allArrived = new Promise<void>((resolve) => {
        allArrivedResolve = resolve;
      });
      let killSentAt = 0;
      const cancelledIds: string[] = [];

      const runner = createSoleurGoRunner({
        queryFactory: async (args) => {
          const handle = await createRemoteQuery({
            transport: session.transport,
            secret: session.secret,
            init: buildBaseInit({
              conversationId: `${SYNTHETIC_CONVERSATION_ID}-${killMode}`,
              scenario: "crash_mid_approval",
              scenarioConfig: {
                pendingCount: 3,
                selfHalfCloseEof: killMode === "EOF",
              },
            }),
            prompt: args.prompt,
            approvalHooks: {
              handleApprovalRequest: async ({ signal }) => {
                pendingArrived += 1;
                if (pendingArrived === 3) {
                  allArrivedResolve?.();
                }
                return await new Promise((_resolve, reject) => {
                  signal.addEventListener(
                    "abort",
                    () => reject(new Error("gate_cancelled")),
                    { once: true },
                  );
                });
              },
              onApprovalCancelled: (reqId, _reason, atMs) => {
                cancelledIds.push(reqId);
                if (killSentAt > 0) {
                  cancelLatenciesMs.push(Math.max(0, atMs - killSentAt));
                }
              },
            },
          });
          return handle.query;
        },
      });

      const rec = createEventRecorder();
      await runner.dispatch({
        conversationId: `${SYNTHETIC_CONVERSATION_ID}-${killMode}`,
        userId: SYNTHETIC_USER_ID,
        userMessage: `trigger ${killMode}`,
        currentRouting: { kind: "soleur_go_pending" },
        events: rec.events,
        persistActiveWorkflow: async () => undefined,
        persona: "command_center",
      });

      await allArrived;
      killSentAt = Date.now();
      if (killMode === "SIGKILL") {
        session.child.kill("SIGKILL");
      } else if (killMode === "SIGTERM") {
        session.child.kill("SIGTERM");
      }

      const end = await rec.waitForWorkflowEnd();
      expect(end.status).toBe("internal_error");
      expect(cancelledIds).toHaveLength(3);
    }

    const sortedCancel = [...cancelLatenciesMs].sort((a, b) => a - b);
    const cancelP95 = percentile(sortedCancel, 95);
    const cancelMax = sortedCancel[sortedCancel.length - 1] ?? 0;
    console.info(
      "S4_BENCHMARK_JSON:",
      JSON.stringify({
        metric: "crash_gate_cancel",
        transport: transportKind,
        samples: sortedCancel.length,
        p95Ms: cancelP95,
        maxMs: cancelMax,
      }),
    );
    expect(cancelMax).toBeLessThanOrEqual(500);
    expect(cancelP95).toBeLessThanOrEqual(100);
  });

  it("T-I3b: preserves stale_resume cold re-dispatch, denied_jti session_revoked, and orderly cold-start close", async () => {
    // Dual-Signal Precedence: fatal("stale_resume") + immediate process.exit(1) -> onStaleResume
    // cold re-dispatch with instance-identity guard (Executor #1 does not clobber Executor #2).
    const activeRegistry = new Map<string, RemoteQueryHandle>();
    let dispatchCount = 0;
    const staleRunner = createSoleurGoRunner({
      queryFactory: async (args) => {
        dispatchCount += 1;
        const isFirst = dispatchCount === 1;
        const session = await spawnTransport(transportKind);
        activeSessions.push(session);
        const handle = await createRemoteQuery({
          transport: session.transport,
          secret: session.secret,
          init: buildBaseInit({
            conversationId: `${SYNTHETIC_CONVERSATION_ID}-stale`,
            resumeSessionId: args.resumeSessionId,
            scenario: isFirst ? "fatal_stale_resume" : "replay",
            scenarioConfig: isFirst ? {} : { turns: [buildTurn1Messages()] },
          }),
          prompt: args.prompt,
          mapFatalError: mapSpikeFatalError,
          onDetachRegistry: (inst) => {
            if (activeRegistry.get(args.conversationId) === inst) {
              activeRegistry.delete(args.conversationId);
            }
          },
        });
        activeRegistry.set(args.conversationId, handle);
        return handle.query;
      },
    });

    const rec1 = createEventRecorder();
    await staleRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-stale`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "resume dead session",
      sessionId: "dead-session-id-123",
      currentRouting: { kind: "soleur_go_pending" },
      events: rec1.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    const staleInfo = await rec1.waitForStaleResume();
    expect(staleInfo.deadSessionId).toBe("dead-session-id-123");

    // Cold re-dispatch Executor #2 immediately.
    const rec2 = createEventRecorder();
    const res2 = await staleRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-stale`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "retry cold after stale resume",
      sessionId: null,
      currentRouting: { kind: "soleur_go_pending" },
      events: rec2.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    await rec2.waitForTurnEnd();
    expect(res2.queryReused).toBe(false);
    expect(rec2.recorded.results).toHaveLength(1);
    expect(activeRegistry.has(`${SYNTHETIC_CONVERSATION_ID}-stale`)).toBe(true);
    staleRunner.closeConversation(`${SYNTHETIC_CONVERSATION_ID}-stale`);

    // 3. Dual-Signal Precedence: fatal("runtime_auth_denied_jti") -> session_revoked.
    const jtiRunner = createSoleurGoRunner({
      queryFactory: async (args) => {
        const session = await spawnTransport(transportKind);
        activeSessions.push(session);
        const handle = await createRemoteQuery({
          transport: session.transport,
          secret: session.secret,
          init: buildBaseInit({
            conversationId: `${SYNTHETIC_CONVERSATION_ID}-jti`,
            scenario: "fatal_denied_jti",
          }),
          prompt: args.prompt,
          mapFatalError: mapSpikeFatalError,
        });
        return handle.query;
      },
    });
    const jtiRec = createEventRecorder();
    await jtiRunner.dispatch({
      conversationId: `${SYNTHETIC_CONVERSATION_ID}-jti`,
      userId: SYNTHETIC_USER_ID,
      userMessage: "revoked turn",
      currentRouting: { kind: "soleur_go_pending" },
      events: jtiRec.events,
      persistActiveWorkflow: async () => undefined,
      persona: "command_center",
    });
    const jtiEnd = await jtiRec.waitForWorkflowEnd();
    expect(jtiEnd).toEqual({
      status: "session_revoked",
      reason: "synthetic_jti_revoked",
      deniedAt: "2026-12-26T00:00:00.000Z",
    });

    // 4. Orderly close before .next() (`startEntry.cancelled` equivalent) -> resolves cleanly with 0 leaked timers.
    const cancelColdSession = await spawnTransport(transportKind);
    activeSessions.push(cancelColdSession);
    const cancelColdHandle = await createRemoteQuery({
      transport: cancelColdSession.transport,
      secret: cancelColdSession.secret,
      init: buildBaseInit({ scenario: "replay", scenarioConfig: { turns: [buildTurn1Messages()] } }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "never consumed" } } as never;
      })(),
    });
    cancelColdHandle.query.close();
    const first = await cancelColdHandle.query.next();
    expect(first.done).toBe(true);
    await cancelColdHandle.waitForClosed();
    expect(cancelColdHandle.getStats().pendingApprovalsCount).toBe(0);
  });

  it("T-I4 & T-U2: rejects bad claim auth/version/order and completes drain cleanly", async () => {
    // 1. Wrong secret (different length -> timingSafeEqual over SHA-256 must NOT throw RangeError).
    const badSecretSession = await spawnTransport(transportKind);
    activeSessions.push(badSecretSession);
    await expect(
      createRemoteQuery({
        transport: badSecretSession.transport,
        secret: "short-wrong-secret",
        init: buildBaseInit(),
        prompt: (async function* () {
          yield { type: "user", message: { role: "user", content: "x" } } as never;
        })(),
      }),
    ).rejects.toThrow(/auth_failed|Invalid claim session secret/);

    // 2. Pre-claim init fails closed.
    const preClaimSession = await spawnTransport(transportKind);
    activeSessions.push(preClaimSession);
    const fatalPromise = new Promise<string>((resolve) => {
      preClaimSession.transport.onFrame((f) => {
        if (f.type === "fatal") resolve(f.code);
      });
    });
    await preClaimSession.transport.send({ type: "init", payload: buildBaseInit() });
    expect(await fatalPromise).toBe("protocol_error");

    // 3. Wrong protocolVersion fails closed.
    const badVerSession = await spawnTransport(transportKind);
    activeSessions.push(badVerSession);
    const verFatalPromise = new Promise<string>((resolve) => {
      badVerSession.transport.onFrame((f) => {
        if (f.type === "fatal") resolve(f.code);
      });
    });
    await badVerSession.transport.send({
      type: "claim",
      protocolVersion: 99,
      sessionId: SYNTHETIC_SESSION_ID,
      secret: badVerSession.secret,
    });
    expect(await verFatalPromise).toBe("version_mismatch");
  });

  it("T-I4b: completes caller-initiated drain cleanly as { done: true }", async () => {
    const drainSession = await spawnTransport(transportKind);
    activeSessions.push(drainSession);
    const drainHandle = await createRemoteQuery({
      transport: drainSession.transport,
      secret: drainSession.secret,
      init: buildBaseInit({ scenario: "replay", scenarioConfig: { turns: [buildTurn1Messages()] } }),
      prompt: (async function* () {
        yield { type: "user", message: { role: "user", content: "drain test" } } as never;
        await new Promise((r) => setTimeout(r, 1_000));
      })(),
    });
    for await (const m of drainHandle.query) {
      if (m.type === "result") break;
    }
    await drainHandle.drain(1_000);
    expect(drainHandle.getStats().state).toBe("CLOSED");
  });
});

describe("T-U2 negative TLS 1.3 mTLS handshake controls", () => {
  it("rejects missing client cert, wrong-CA client cert, serverAuth leaf as client, and wrong servername", async () => {
    const bundle = mintEphemeralMtlsBundle();
    const rogueRoot = mintRoot("soleur-s4-rogue-root");
    const rogueClientLeaf = mintLeaf(rogueRoot, "soleur-s4-rogue-client", [], "clientAuth");
    const wrongEkuClientLeaf = mintLeaf(bundle.clientRoot, "soleur-s4-wrong-eku", ["localhost"], "serverAuth");

    const server = tls.createServer(
      {
        minVersion: "TLSv1.3",
        maxVersion: "TLSv1.3",
        cert: bundle.serverLeaf.certPem,
        key: bundle.serverLeaf.keyPem,
        ca: bundle.clientRoot.certPem,
        requestCert: true,
        rejectUnauthorized: true,
      },
      (sock) => {
        sock.destroy();
      },
    );
    await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
    const port = (server.address() as { port: number }).port;

    const attempt = (opts: tls.ConnectionOptions): Promise<boolean> =>
      new Promise((resolve) => {
        const sock = tls.connect({
          host: "127.0.0.1",
          port,
          minVersion: "TLSv1.3",
          maxVersion: "TLSv1.3",
          ca: bundle.serverRoot.certPem,
          rejectUnauthorized: true,
          ...opts,
        });
        let settled = false;
        const finish = (ok: boolean): void => {
          if (settled) return;
          settled = true;
          sock.destroy();
          resolve(ok);
        };
        sock.once("secureConnect", () => {
          // Wait briefly for server TLS 1.3 post-handshake cert alert / close.
          setTimeout(() => finish(!sock.destroyed && sock.authorized), 40);
        });
        sock.once("error", () => finish(false));
        sock.once("close", () => finish(false));
      });

    try {
      // 1. Missing client cert -> rejected.
      expect(await attempt({ servername: "localhost" })).toBe(false);
      // 2. Wrong-CA client cert -> rejected.
      expect(
        await attempt({
          servername: "localhost",
          cert: rogueClientLeaf.certPem,
          key: rogueClientLeaf.keyPem,
        }),
      ).toBe(false);
      // 3. serverAuth leaf presented as client cert -> rejected (EKU mismatch).
      expect(
        await attempt({
          servername: "localhost",
          cert: wrongEkuClientLeaf.certPem,
          key: wrongEkuClientLeaf.keyPem,
        }),
      ).toBe(false);
      // 4. Wrong servername (not "localhost") -> rejected by client hostname verification.
      expect(
        await attempt({
          servername: "wrong-host.example",
          cert: bundle.clientLeaf.certPem,
          key: bundle.clientLeaf.keyPem,
        }),
      ).toBe(false);
    } finally {
      server.close();
    }
  });
});
