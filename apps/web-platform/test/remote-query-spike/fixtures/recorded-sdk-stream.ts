/**
 * Stage 0 Spike S4 (#9846) — Recorded multi-turn synthetic SDKMessage corpus
 * and large-frame backpressure generator.
 *
 * Zero real tenant data, zero real credentials, zero real repo paths.
 */
import type { SDKMessage } from "@anthropic-ai/claude-agent-sdk";

export const SYNTHETIC_SESSION_ID = "s4-session-00000000-0000-4000-8000-000000000001";
export const SYNTHETIC_CONVERSATION_ID = "s4-conv-00000000-0000-4000-8000-000000000001";
export const SYNTHETIC_USER_ID = "s4-user-00000000-0000-4000-8000-000000000001";
export const SYNTHETIC_WORKSPACE_ID = "s4-ws-00000000-0000-4000-8000-000000000001";

/**
 * Turn 1 recorded SDKMessage stream covering:
 * - system:init (passthrough for tapAgentAuthFailure)
 * - assistant text with stop-gate markup + Bash tool_use
 * - tool_progress heartbeat
 * - user tool_use_result (preserving tool_use_result payload)
 * - assistant interactive AskUserQuestion tool_use (for respondToToolUse)
 * - result with 4-axis token usage & cost
 */
export function buildTurn1Messages(sessionId: string = SYNTHETIC_SESSION_ID): SDKMessage[] {
  return [
    {
      type: "system",
      subtype: "init",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000101",
      cwd: "/workspaces/s4-synthetic",
      tools: ["Read", "Bash", "AskUserQuestion"],
      mcp_servers: [],
      model: "claude-sonnet-4-6",
      permissionMode: "default",
      apiKeySource: "user",
      slash_commands: [],
      output_style: "default",
      skills: [],
      plugins: [],
      claude_code_version: "2.1.321",
      agents: [],
      betas: [],
    } as unknown as SDKMessage,
    {
      type: "assistant",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000102",
      parent_tool_use_id: null,
      message: {
        id: "msg_s4_turn1_1",
        type: "message",
        role: "assistant",
        model: "claude-sonnet-4-6",
        content: [
          {
            type: "text",
            text: "Routing to spike verification — inspecting workspace state.",
          },
          {
            type: "tool_use",
            id: "toolu_s4_bash_1",
            name: "Bash",
            input: { command: "echo s4-parity-ok" },
          },
        ],
        stop_reason: "tool_use",
        stop_sequence: null,
        usage: {
          input_tokens: 120,
          output_tokens: 45,
          cache_read_input_tokens: 30,
          cache_creation_input_tokens: 10,
        },
      },
    } as unknown as SDKMessage,
    {
      type: "tool_progress",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000103",
      tool_use_id: "toolu_s4_bash_1",
      tool_name: "Bash",
      parent_tool_use_id: null,
      elapsed_time_seconds: 1.5,
    } as unknown as SDKMessage,
    {
      type: "user",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000104",
      parent_tool_use_id: null,
      tool_use_result: {
        stdout: "s4-parity-ok\n",
        stderr: "",
        interrupted: false,
        isImage: false,
      },
      message: {
        role: "user",
        content: [
          {
            type: "tool_result",
            tool_use_id: "toolu_s4_bash_1",
            content: "s4-parity-ok\n",
            is_error: false,
          },
        ],
      },
    } as unknown as SDKMessage,
    {
      type: "assistant",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000105",
      parent_tool_use_id: null,
      message: {
        id: "msg_s4_turn1_2",
        type: "message",
        role: "assistant",
        model: "claude-sonnet-4-6",
        content: [
          {
            type: "text",
            text: "Workspace check completed cleanly.",
          },
        ],
        stop_reason: "end_turn",
        stop_sequence: null,
        usage: {
          input_tokens: 180,
          output_tokens: 24,
          cache_read_input_tokens: 90,
          cache_creation_input_tokens: 0,
        },
      },
    } as unknown as SDKMessage,
    {
      type: "result",
      subtype: "success",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000106",
      is_error: false,
      duration_ms: 420,
      duration_api_ms: 350,
      num_turns: 1,
      result: "Workspace check completed cleanly.",
      total_cost_usd: 0.0042,
      usage: {
        input_tokens: 300,
        output_tokens: 69,
        cache_read_input_tokens: 120,
        cache_creation_input_tokens: 10,
      },
      modelUsage: {},
      permission_denials: [],
    } as unknown as SDKMessage,
  ];
}

/**
 * Turn 2 warm-reuse recorded SDKMessage stream (`queryReused: true`).
 */
export function buildTurn2Messages(sessionId: string = SYNTHETIC_SESSION_ID): SDKMessage[] {
  return [
    {
      type: "assistant",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000201",
      parent_tool_use_id: null,
      message: {
        id: "msg_s4_turn2_1",
        type: "message",
        role: "assistant",
        model: "claude-sonnet-4-6",
        content: [
          {
            type: "text",
            text: "Warm Turn 2 acknowledged over reused RemoteQuery.",
          },
        ],
        stop_reason: "end_turn",
        stop_sequence: null,
        usage: {
          input_tokens: 220,
          output_tokens: 18,
          cache_read_input_tokens: 180,
          cache_creation_input_tokens: 0,
        },
      },
    } as unknown as SDKMessage,
    {
      type: "result",
      subtype: "success",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000202",
      is_error: false,
      duration_ms: 190,
      duration_api_ms: 150,
      num_turns: 2,
      result: "Warm Turn 2 acknowledged over reused RemoteQuery.",
      total_cost_usd: 0.0019,
      usage: {
        input_tokens: 220,
        output_tokens: 18,
        cache_read_input_tokens: 180,
        cache_creation_input_tokens: 0,
      },
      modelUsage: {},
      permission_denials: [],
    } as unknown as SDKMessage,
  ];
}

/**
 * Turn 1 message carrying a CLI sign-in failure reply so differential parity verifies
 * `rewriteAgentAuthFailure` + `onAgentAuthFailure` firing identically.
 */
export function buildAuthFailureMessages(sessionId: string = SYNTHETIC_SESSION_ID): SDKMessage[] {
  return [
    {
      type: "assistant",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000301",
      parent_tool_use_id: null,
      message: {
        id: "msg_s4_auth_1",
        type: "message",
        role: "assistant",
        model: "claude-sonnet-4-6",
        content: [
          {
            type: "text",
            text: "Invalid API key · Please run /login",
          },
        ],
        stop_reason: "end_turn",
        stop_sequence: null,
        usage: {
          input_tokens: 10,
          output_tokens: 8,
          cache_read_input_tokens: 0,
          cache_creation_input_tokens: 0,
        },
      },
    } as unknown as SDKMessage,
    {
      type: "result",
      subtype: "error_during_execution",
      session_id: sessionId,
      uuid: "00000000-0000-4000-8000-000000000302",
      is_error: true,
      duration_ms: 85,
      duration_api_ms: 60,
      num_turns: 1,
      result: "Invalid API key · Please run /login",
      total_cost_usd: 0,
      usage: {
        input_tokens: 10,
        output_tokens: 8,
        cache_read_input_tokens: 0,
        cache_creation_input_tokens: 0,
      },
      modelUsage: {},
      permission_denials: [],
    } as unknown as SDKMessage,
  ];
}

/**
 * Generate a deterministic large synthetic SDKMessage (~8.5 KiB JSON) for the
 * >= 2,000 frames / >= 16 MiB backpressure benchmark.
 */
export function buildLargeBackpressureMessage(index: number, payloadChars: number = 8_500): SDKMessage {
  const chunk = "S".repeat(payloadChars);
  return {
    type: "assistant",
    session_id: SYNTHETIC_SESSION_ID,
    uuid: `00000000-0000-4000-9000-${String(index).padStart(12, "0")}`,
    parent_tool_use_id: null,
    message: {
      id: `msg_s4_bp_${index}`,
      type: "message",
      role: "assistant",
      model: "claude-sonnet-4-6",
      content: [
        {
          type: "text",
          text: `bp-${index}:${chunk}`,
        },
      ],
      stop_reason: null,
      stop_sequence: null,
      usage: {
        input_tokens: 1,
        output_tokens: 1,
        cache_read_input_tokens: 0,
        cache_creation_input_tokens: 0,
      },
    },
  } as unknown as SDKMessage;
}
