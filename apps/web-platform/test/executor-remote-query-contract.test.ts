import { readFileSync } from "node:fs";
import path from "node:path";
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
  type QueryFactoryInitProjectionInput,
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

  it("stays a zero-import pure leaf module with zero service-role constructor tokens", () => {
    const src = readFileSync(
      path.join(__dirname, "..", "server", "executor-remote-query-contract.ts"),
      "utf8",
    );
    expect(src).not.toMatch(/^\s*import\s+/m);
    expect(src).not.toMatch(/\b(createServiceClient|getServiceClient)\b/);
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
        errorCode: "none",
        errorMessage: "",
        isError: false,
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

  it("parses and serializes every valid ExecutorToControlMessage variant including benign *_tokens telemetry and acyclic DAGs", () => {
    const sharedLeaf = { source: "unit" };
    const messages: ExecutorToControlMessage[] = [
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "sdk_message",
        turnId: "turn-1",
        payload: { kind: "assistant_text", text: "Tests passed.", a: sharedLeaf, b: sharedLeaf },
      },
      {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "approval_request",
        requestId: "req-2",
        gateKind: "broker_approval",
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
      expect(inboundKey.code).toBe("forbidden_secret_field");
    }

    const withSecretValueInOutbound: ControlToExecutorMessage = {
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "approval_decision",
      requestId: "req-secret",
      gateKind: "review_gate",
      decision: "allow",
      reason: "KEY_sk-or-v1-0123456789abcdef0123456789abcdef",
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

    const withJwtAndBearer = [
      ["eyJhbGciOi", "JIUzI1NiJ9.", "eyJzdWIiOi", "IxMjM0NTY3ODkwIn0.", "abcdefghijklmnop"].join(""),
      "Bearer syntheticOpaqueTokenValue12345",
      ["sk_", "live_", "0123456789abcdef"].join(""),
      ["AK", "IA", "0123456789ABCDEF"].join(""),
    ];
    for (const syntheticSecret of withJwtAndBearer) {
      const check = assertNoForbiddenSecretFields({ note: syntheticSecret });
      expect(check.ok).toBe(false);
      if (!check.ok) expect(check.code).toBe("forbidden_secret_value");
    }
  });

  it("Guard 1 Row 2: rejects nested secret keys, kebab/dot variants, secret-valued keys, and unknown envelope fields", () => {
    for (const keyName of ["broker-encryption-key", "my-api-key", "tenant-private-key", "provider.api.key"]) {
      const nestedSecret = {
        protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
        type: "tool_rpc",
        requestId: "rpc-nested",
        toolName: "batch",
        args: {
          items: [
            { ok: true, name: "first" },
            { meta: { [keyName]: "synthetic-hex" } },
          ],
        },
      };
      const resNested = parseExecutorToControlMessage(nestedSecret);
      expect(resNested.ok).toBe(false);
      if (!resNested.ok) {
        expect(resNested.code).toBe("forbidden_secret_field");
        expect(resNested.message).not.toContain("synthetic-hex");
      }
    }

    const secretInKey = parseExecutorToControlMessage({
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "tool_rpc",
      requestId: "rpc-keyval",
      toolName: "echo",
      args: { "sk-or-v1-0123456789abcdef": 1 },
    });
    expect(secretInKey.ok).toBe(false);
    if (!secretInKey.ok) {
      expect(secretInKey.code).toBe("forbidden_secret_value");
      expect(secretInKey.message).not.toContain("sk-or-v1-");
    }

    const extraField = { ...VALID_INIT, extraField: 1 };
    const resExtra = parseControlToExecutorMessage(extraField);
    expect(resExtra.ok).toBe(false);
    if (!resExtra.ok) {
      expect(resExtra.code).toBe("unknown_field");
    }
  });

  it("rejects toJSON smuggling, boxed String, custom prototypes, accessors, BigInt, and invalid tool_rpc_result optional fields", () => {
    const toJsonSmuggle = serializeControlToExecutorMessage({
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "tool_rpc_result",
      requestId: "rpc-tojson",
      ok: true,
      result: {
        toJSON() {
          return { OPENROUTER_API_KEY: "sk-or-v1-0123456789abcdef" };
        },
      },
    });
    expect(toJsonSmuggle.ok).toBe(false);
    if (!toJsonSmuggle.ok) expect(toJsonSmuggle.code).toBe("invalid_field_type");

    const boxedSecret = assertNoForbiddenSecretFields({ note: new String("sk-or-v1-0123456789abcdef") });
    expect(boxedSecret.ok).toBe(false);
    if (!boxedSecret.ok) expect(boxedSecret.code).toBe("invalid_field_type");

    const withGetter: Record<string, unknown> = {};
    Object.defineProperty(withGetter, "note", {
      enumerable: true,
      get() {
        return "safe";
      },
    });
    const getterRes = assertNoForbiddenSecretFields(withGetter);
    expect(getterRes.ok).toBe(false);
    if (!getterRes.ok) expect(getterRes.code).toBe("invalid_field_type");

    const customProto = Object.create({ polluted: true }) as Record<string, unknown>;
    const protoRes = assertNoForbiddenSecretFields({ nested: customProto });
    expect(protoRes.ok).toBe(false);
    if (!protoRes.ok) expect(protoRes.code).toBe("invalid_field_type");

    const bigIntRes = serializeControlToExecutorMessage({
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "tool_rpc_result",
      requestId: "rpc-big",
      ok: true,
      result: { n: BigInt(42) },
    });
    expect(bigIntRes.ok).toBe(false);
    if (!bigIntRes.ok) expect(bigIntRes.code).toBe("invalid_field_type");

    const badRpcOpt = parseControlToExecutorMessage({
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "tool_rpc_result",
      requestId: "rpc-bad-opt",
      ok: false,
      errorCode: 123,
      isError: "yes",
    });
    expect(badRpcOpt.ok).toBe(false);
    if (!badRpcOpt.ok) expect(badRpcOpt.code).toBe("invalid_field_type");
  });

  it("rejects missing required fields, bad version/type, prototype keys, cycles, and depth > 32", () => {
    const noPersona = { ...VALID_INIT } as Record<string, unknown>;
    delete noPersona.persona;
    const noPersonaRes = parseControlToExecutorMessage(noPersona);
    expect(noPersonaRes.ok).toBe(false);
    if (!noPersonaRes.ok) expect(noPersonaRes.code).toBe("missing_field");

    const noWorkspace = { ...VALID_INIT } as Record<string, unknown>;
    delete noWorkspace.workspaceId;
    const noWorkspaceRes = parseControlToExecutorMessage(noWorkspace);
    expect(noWorkspaceRes.ok).toBe(false);
    if (!noWorkspaceRes.ok) expect(noWorkspaceRes.code).toBe("missing_field");

    const badVer = parseControlToExecutorMessage({ ...VALID_INIT, protocolVersion: "executor.remote-query.v99" });
    expect(badVer.ok).toBe(false);
    if (!badVer.ok) expect(badVer.code).toBe("invalid_protocol_version");

    const badType = parseExecutorToControlMessage({
      protocolVersion: EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION,
      type: "not_a_real_type",
    });
    expect(badType.ok).toBe(false);
    if (!badType.ok) expect(badType.code).toBe("unknown_message_type");

    const protoObj = JSON.parse(
      `{"protocolVersion":"${EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION}","type":"tool_rpc","requestId":"r1","toolName":"t","args":{"__proto__":{"admin":true}}}`,
    );
    const protoRes = parseExecutorToControlMessage(protoObj);
    expect(protoRes.ok).toBe(false);
    if (!protoRes.ok) {
      expect(protoRes.code).toBe("forbidden_prototype_key");
    }

    const cyclic: Record<string, unknown> = { a: 1 };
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

  it("toRemoteQueryInitPayload strips QueryFactoryArgs closure callbacks and rejects non-plain inputs", () => {
    const badInput = toRemoteQueryInitPayload(null as unknown as QueryFactoryInitProjectionInput);
    expect(badInput.ok).toBe(false);
    if (!badInput.ok) expect(badInput.code).toBe("invalid_payload");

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
