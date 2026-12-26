import { describe, expect, it } from "vitest";
import {
  EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
  CONTROL_TO_EXECUTOR_TYPES,
  EXECUTOR_TO_CONTROL_TYPES,
  assertNoForbiddenSecretFields,
  parseControlToExecutorMessage,
  parseExecutorToControlMessage,
  serializeControlToExecutorMessage,
  serializeExecutorToControlMessage,
  toRemoteQueryInitPayload,
  type ControlToExecutorMessage,
  type ExecutorToControlMessage,
} from "../server/executor-remote-query-contract";

const VALID_INIT: ControlToExecutorMessage = {
  protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
  type: "init",
  attemptId: "att-1234_abc",
  persona: "command_center",
  workspaceId: "00000000-0000-4000-8000-000000000001",
  userId: "00000000-0000-4000-8000-000000000002",
  conversationId: "00000000-0000-4000-8000-000000000003",
  cwd: "/workspace/repo",
  pluginPath: "/opt/soleur/plugin",
  systemPrompt: "You are a helpful engineering assistant.",
  routineAuthoring: false,
  crmLead: false,
};

describe("executor-remote-query-contract (Guard 1 secret-free wire boundary)", () => {
  it("exports frozen protocol version and complete control/executor message types", () => {
    expect(EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION).toBe("executor.remote-query.v1");
    expect(CONTROL_TO_EXECUTOR_TYPES).toEqual([
      "init",
      "user_message",
      "approval_decision",
      "tool_rpc_result",
      "ack_posture",
      "jwt_refresh",
      "interrupt",
      "close",
    ]);
    expect(EXECUTOR_TO_CONTROL_TYPES).toEqual([
      "sdk_message",
      "approval_request",
      "tool_rpc",
      "telemetry",
      "session_id",
      "fatal",
      "exit",
    ]);
  });

  it("parses and serializes every valid ControlToExecutorMessage variant", () => {
    const messages: ControlToExecutorMessage[] = [
      VALID_INIT,
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "user_message",
        turnId: "turn-1",
        seq: 1,
        text: "Run tests",
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "approval_decision",
        requestId: "req-1",
        gateKind: "review_gate",
        decision: "allow",
        reason: "Approved by workspace owner",
        metadata: { reviewerRole: "owner" },
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "tool_rpc_result",
        requestId: "rpc-1",
        ok: true,
        result: { status: "clean", changedFiles: 2 },
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "ack_posture",
        bashAutonomous: false,
        networkMode: "broker_hop",
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "jwt_refresh",
        leaseEpoch: 2,
        refreshNonce: "nonce-abc-123",
        expiresAt: "2026-12-26T12:00:00Z",
        revoked: false,
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "interrupt",
        turnId: "turn-1",
        seq: 1,
        reason: "user_requested",
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "close",
        reason: "disconnected",
        graceMs: 5000,
      },
    ];

    for (const msg of messages) {
      const ser = serializeControlToExecutorMessage(msg);
      expect(ser.ok).toBe(true);
      if (!ser.ok) continue;
      const parsed = parseControlToExecutorMessage(JSON.parse(ser.json));
      expect(parsed.ok).toBe(true);
      if (parsed.ok) {
        expect(parsed.message).toEqual(msg);
      }
    }
  });

  it("parses and serializes every valid ExecutorToControlMessage variant including benign *_tokens telemetry", () => {
    const messages: ExecutorToControlMessage[] = [
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "sdk_message",
        turnId: "turn-1",
        payload: { kind: "assistant_text", text: "Tests passed." },
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "approval_request",
        requestId: "req-2",
        gateKind: "credential_vend",
        toolName: "Bash",
        summary: "git push origin feat-branch",
        deadlineMs: 60_000,
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "tool_rpc",
        requestId: "rpc-2",
        toolName: "kb_search",
        args: { query: "ADR-325", limit: 5 },
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "telemetry",
        event: "turn_usage",
        metrics: {
          input_tokens: 120,
          output_tokens: 45,
          cache_read_input_tokens: 10,
          tokenUsage: { total: 175 },
        },
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "session_id",
        sdkSessionId: "sess-1234",
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "fatal",
        code: "sandbox_exited",
        message: "Executor process exited unexpectedly",
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "exit",
        exitCode: 0,
        signal: null,
      },
    ];

    for (const msg of messages) {
      const ser = serializeExecutorToControlMessage(msg);
      expect(ser.ok).toBe(true);
      if (!ser.ok) continue;
      const parsed = parseExecutorToControlMessage(JSON.parse(ser.json));
      expect(parsed.ok).toBe(true);
      if (parsed.ok) {
        expect(parsed.message).toEqual(msg);
      }
    }
  });

  it("Guard 1 Row 1: rejects forbidden secret keys and secret value prefixes on inbound AND outbound chokepoints", () => {
    const withTopLevelKey = {
      ...VALID_INIT,
      OPENROUTER_API_KEY: "synthetic-placeholder-value",
    };
    const inboundKey = parseControlToExecutorMessage(withTopLevelKey);
    expect(inboundKey.ok).toBe(false);
    if (!inboundKey.ok) {
      expect(["forbidden_secret_field", "unknown_field"]).toContain(inboundKey.code);
    }

    const withSecretValueInOutbound: ControlToExecutorMessage = {
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "approval_decision",
      requestId: "req-secret",
      gateKind: "review_gate",
      decision: "allow",
      reason: "Bearer sk-or-v1-0123456789abcdef0123456789abcdef",
    };
    const outboundVal = serializeControlToExecutorMessage(withSecretValueInOutbound);
    expect(outboundVal.ok).toBe(false);
    if (!outboundVal.ok) {
      expect(outboundVal.code).toBe("forbidden_secret_value");
    }

    const withAnthropicPrefix: ExecutorToControlMessage = {
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "tool_rpc",
      requestId: "rpc-leak",
      toolName: "echo",
      args: { note: "sk-ant-api03-syntheticvalue123456" },
    };
    const outboundExec = serializeExecutorToControlMessage(withAnthropicPrefix);
    expect(outboundExec.ok).toBe(false);
    if (!outboundExec.ok) {
      expect(outboundExec.code).toBe("forbidden_secret_value");
    }
  });

  it("Guard 1 Row 2: rejects nested secret keys inside second array element, separator variants, and unknown envelope fields", () => {
    const nestedSecret = {
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "tool_rpc",
      requestId: "rpc-nested",
      toolName: "batch",
      args: {
        items: [
          { ok: true, name: "first" },
          { meta: { "broker-encryption-key": "synthetic-hex" } },
        ],
      },
    };
    const resNested = parseExecutorToControlMessage(nestedSecret);
    expect(resNested.ok).toBe(false);
    if (!resNested.ok) {
      expect(resNested.code).toBe("forbidden_secret_field");
      expect(resNested.message).not.toContain("synthetic-hex");
    }

    const extraField = { ...VALID_INIT, extraField: 1 };
    const resExtra = parseControlToExecutorMessage(extraField);
    expect(resExtra.ok).toBe(false);
    if (!resExtra.ok) {
      expect(resExtra.code).toBe("unknown_field");
    }
  });

  it("rejects missing required persona (ADR-113), missing workspaceId (#4767), prototype keys, cycles, and depth > 32", () => {
    const noPersona = { ...VALID_INIT } as Record<string, unknown>;
    delete noPersona.persona;
    expect(parseControlToExecutorMessage(noPersona).ok).toBe(false);

    const noWorkspace = { ...VALID_INIT } as Record<string, unknown>;
    delete noWorkspace.workspaceId;
    expect(parseControlToExecutorMessage(noWorkspace).ok).toBe(false);

    const protoObj = JSON.parse('{"__proto__":{"polluted":true}}') as unknown;
    const protoCheck = assertNoForbiddenSecretFields(protoObj);
    expect(protoCheck.ok).toBe(false);
    if (!protoCheck.ok) {
      expect(protoCheck.code).toBe("forbidden_prototype_key");
    }

    const cyclic: Record<string, unknown> = { ok: true };
    cyclic.self = cyclic;
    const cycleCheck = assertNoForbiddenSecretFields(cyclic);
    expect(cycleCheck.ok).toBe(false);
    if (!cycleCheck.ok) {
      expect(cycleCheck.code).toBe("cyclic_payload");
    }

    let deep: Record<string, unknown> = { leaf: 1 };
    for (let i = 0; i < 36; i += 1) {
      deep = { nested: deep };
    }
    const depthCheck = assertNoForbiddenSecretFields(deep);
    expect(depthCheck.ok).toBe(false);
    if (!depthCheck.ok) {
      expect(depthCheck.code).toBe("max_depth_exceeded");
    }
  });

  it("toRemoteQueryInitPayload strips QueryFactoryArgs closure callbacks and builds a valid init message", () => {
    const projected = toRemoteQueryInitPayload({
      attemptId: "att-proj-1",
      persona: "support",
      workspaceId: "00000000-0000-4000-8000-000000000001",
      userId: "00000000-0000-4000-8000-000000000002",
      conversationId: "00000000-0000-4000-8000-000000000003",
      cwd: "/opt/soleur/plugin",
      pluginPath: "/opt/soleur/plugin",
      systemPrompt: "Support persona prompt.",
      setDelegationContext: () => undefined,
      setBashAutonomous: () => undefined,
      setAuthScheme: () => undefined,
      setReplayContext: () => undefined,
      onResumeDropped: () => undefined,
    });
    expect(projected.ok).toBe(true);
    if (projected.ok) {
      expect(projected.message.type).toBe("init");
      expect(projected.message.persona).toBe("support");
      expect(Object.keys(projected.message)).not.toContain("setDelegationContext");
      expect(Object.keys(projected.message)).not.toContain("onResumeDropped");
    }
  });
});
