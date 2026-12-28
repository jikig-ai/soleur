// Frames of hosted chat turns that did not end normally, copied from what claude-agent-sdk 0.3.354 / CLI 2.1.354
// emitted against a local mock of the API on 2026-12-28 (#14551). Ids, timings and unread keys are left out.
import type { SDKMessage } from "@anthropic-ai/claude-agent-sdk";

import { AGENT_DEFAULT_MODEL } from "@/server/agent-model-defaults";

/** The model the CLI falls back to after a refusal, as measured. */
export const CLI_FALLBACK_MODEL = "claude-sonnet-5";
/** Vendor text that must never reach a founder. */
export const VENDOR_REFUSAL_TEXT =
  "API Error: Sonnet 5's safeguards flagged this message. Learn more: https://support.claude.com/en/articles/14604842\n\nDetails: `[cyber]`\n\nMessage ID: msg_mock_2";
export const VENDOR_CUT_TEXT =
  "API Error: Claude's response exceeded the 128000 output token maximum. To configure this behavior, set the CLAUDE_CODE_MAX_OUTPUT_TOKENS environment variable.";
export const VENDOR_CONTEXT_TEXT = "API Error: The model has reached its context window limit.";
export const VENDOR_400_TEXT = "API Error: 400 synthetic bad request";
/** `stop_details.explanation`: model-written prose, never a tag. */
export const VENDOR_EXPLANATION = "secret expl";

const S = { session_id: "sess-1", parent_tool_use_id: null };
const frame = (f: Record<string, unknown>): SDKMessage => ({ ...S, ...f }) as unknown as SDKMessage;

export const init = (model: string = AGENT_DEFAULT_MODEL) =>
  frame({ type: "system", subtype: "init", model, apiKeySource: "ANTHROPIC_API_KEY" });

export const answer = (text: string, model: string = AGENT_DEFAULT_MODEL) =>
  frame({ type: "assistant", message: { model, role: "assistant", stop_reason: null, content: [{ type: "text", text }] } });

/** Vendor instructions to the model, sent as user messages. */
export const CLI_RESUME_TEXT =
  "Output token limit hit. Resume directly — no apology, no recap of what you were doing. Pick up mid-thought if that is where the cut happened. Break remaining work into smaller pieces.";
export const CLI_RETRY_TEXT =
  "Your response above was stopped by a safety classifier — this is not a tool or API error. The rest of it was withheld, and tool calls in it that had not finished did not run. Do not produce that content again, even reworded.";

const instruction = (text: string, extra: Record<string, unknown> = {}) =>
  frame({ type: "user", isSynthetic: true, message: { role: "user", content: [{ type: "text", text }] }, ...extra });
/** After a cut answer, before the model goes on. */
export const resumeInstruction = () => instruction(CLI_RESUME_TEXT);
/** After the first refusal, before the same model tries once more. */
export const retryInstruction = (refusedMessageId: string) =>
  instruction(CLI_RETRY_TEXT, { refusal_retry: true, refused_message_id: refusedMessageId });

/** An answer whose text a later frame can name: by `id` in `retryInstruction`, by `uuid` in the other two. */
export const namedAnswer = (text: string, name: string, extra: Record<string, unknown> = {}, model: string = AGENT_DEFAULT_MODEL) =>
  frame({
    type: "assistant",
    uuid: `uuid-${name}`,
    message: { id: `msg-${name}`, model, role: "assistant", stop_reason: null, content: [{ type: "text", text }] },
    ...extra,
  });

export const fallbackNotice = (
  category: string | null = "cyber",
  scope: "session" | "local" = "session",
  retracted: string[] = [],
) =>
  frame({
    type: "system",
    subtype: "model_refusal_fallback",
    trigger: "refusal",
    direction: "retry",
    scope,
    original_model: AGENT_DEFAULT_MODEL,
    fallback_model: CLI_FALLBACK_MODEL,
    api_refusal_category: category,
    api_refusal_explanation: VENDOR_EXPLANATION,
    retracted_message_uuids: retracted,
    content: "Sonnet's safeguards flagged this session.",
  });

const synthetic = (text: string, message: Record<string, unknown>, extra: Record<string, unknown>) =>
  frame({
    type: "assistant",
    is_api_error_message: true,
    message: {
      model: "<synthetic>",
      role: "assistant",
      stop_reason: "stop_sequence",
      stop_details: null,
      content: [{ type: "text", text }],
      ...message,
    },
    ...extra,
  });

export const refusalNotice = (category: string | null = "cyber") =>
  synthetic(
    VENDOR_REFUSAL_TEXT,
    { stop_reason: "refusal", stop_details: { type: "refusal", category, explanation: VENDOR_EXPLANATION } },
    { error: "invalid_request" },
  );

export const cutNotice = (cut: "output_limit" | "context_window" = "output_limit") =>
  synthetic(cut === "output_limit" ? VENDOR_CUT_TEXT : VENDOR_CONTEXT_TEXT, {}, {
    error: "max_output_tokens",
    api_error: "max_output_tokens",
    api_error_params: { cut },
  });

export const badRequestNotice = () =>
  synthetic(VENDOR_400_TEXT, {}, { error: "unknown", api_error_status: 400, api_error_type: "invalid_request_error" });

export const creditNotice = () =>
  synthetic("Credit balance is too low", {}, { error: "billing_error", api_error_status: 400 });

export const result = (extra: Record<string, unknown> = {}) =>
  frame({
    type: "result",
    subtype: "success",
    is_error: false,
    stop_reason: "end_turn",
    api_error_status: null,
    total_cost_usd: 0.012,
    usage: { input_tokens: 1000, output_tokens: 1000 },
    modelUsage: {},
    ...extra,
  });

/** A partial answer that the same model refuses twice; then the fallback model answers. */
export const refusedTwice = (fallbackText: string) => [
  namedAnswer("Partial A.", "1"),
  retryInstruction("msg-1"),
  namedAnswer("Partial A.", "2"),
  fallbackNotice("cyber", "session", ["uuid-2"]),
  namedAnswer(fallbackText, "3", { supersedes: ["uuid-2"] }, CLI_FALLBACK_MODEL),
];

export const refusedResult = () => result({ is_error: true, stop_reason: "refusal", result: VENDOR_REFUSAL_TEXT });
/** The result of a cut turn says `stop_sequence`: only the notice carries the real reason. */
export const cutResult = () =>
  result({ is_error: true, stop_reason: "stop_sequence", api_error: "max_output_tokens", result: VENDOR_CUT_TEXT });
export const badRequestResult = () =>
  result({ is_error: true, stop_reason: "stop_sequence", api_error_status: 400, total_cost_usd: 0, result: VENDOR_400_TEXT });
/** `maxBudgetUsd` reached: no vendor message comes before it, and no `result` text in it. */
export const budgetResult = (stopReason: string | null = "end_turn") =>
  result({ is_error: true, subtype: "error_max_budget_usd", stop_reason: stopReason, total_cost_usd: 5.128 });

/** What the SDK iterator throws after an `is_error` result once the input is closed (always, for a string prompt). */
export const errorResultEcho = (text: string) => new Error(`Claude Code returned an error result: ${text}`);
