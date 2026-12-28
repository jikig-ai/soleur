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

/** An API error that the CLI gave up on: the text and the `error` code it gives each status, then the result. */
export const API_ERRORS = {
  400: { error: "unknown", type: "invalid_request_error", text: VENDOR_400_TEXT },
  403: { error: "authentication_failed", type: "permission_error", text: "API Error: 403 Your API key does not have access to the model claude-sonnet-5-6" },
  404: { error: "model_not_found", type: "not_found_error", text: "There's an issue with the selected model (claude-sonnet-5-6). It may not exist or you may not have access to it." },
  429: { error: "rate_limit", type: "rate_limit_error", text: "API Error: Request rejected (429) \u00B7 slow down" },
  529: { error: "server_error", type: "overloaded_error", text: "API Error: 529 Overloaded. This is a server-side issue, usually temporary \u2014 try again in a moment." },
} as const;
export const apiError = (status: keyof typeof API_ERRORS, more: { text?: string; api_error_type?: string } = {}) => {
  const { error, type } = API_ERRORS[status];
  const { text = API_ERRORS[status].text, ...extra } = more;
  return [
    synthetic(text, {}, { error, api_error_status: status, api_error_type: type, ...extra }),
    result({ is_error: true, stop_reason: "stop_sequence", api_error_status: status, total_cost_usd: 0, result: text }),
  ];
};
/** A 403 and a 404 that are not about the model. For every 404 the CLI writes the same text, so only the type differs. */
export const otherForbidden = () => apiError(403, { text: "API Error: 403 This workspace is not allowed to call the API" });
export const otherNotFound = () => apiError(404, { api_error_type: "api_error" });
/** 403 answers about the founder's account. */
export const ORG_TEXT =
  "Claude Code can't use your Claude subscription, usually because your plan has ended or a payment is past due \u00B7 Pay or renew at https://claude.ai/settings/billing (if you just paid, try again shortly)";
const account403 = (error: string, text: string, extra: Record<string, unknown> = {}) => [
  synthetic(text, {}, { error, api_error_status: 403, api_error_type: "permission_error", ...extra }),
  result({ is_error: true, stop_reason: "stop_sequence", api_error_status: 403, total_cost_usd: 0, result: text }),
];
export const accountRefused = (error = "oauth_org_not_allowed") => account403(error, ORG_TEXT);
export const tokenRevoked = () =>
  account403("authentication_failed", "Failed to authenticate: OAuth token revoked. Log in again.", { api_error: "token_revoked" });
/** The founder's own monthly limit: a 400 like any other, but for its text. */
export const USAGE_LIMIT_TEXT =
  "API Error: 400 You have reached your specified API usage limits. You will regain access on 2027-01-01 at 00:00 UTC.";
export const usageLimit = () => [
  synthetic(USAGE_LIMIT_TEXT, {}, { error: "unknown", api_error_status: 400 }),
  result({ is_error: true, stop_reason: "stop_sequence", api_error_status: 400, total_cost_usd: 0, result: USAGE_LIMIT_TEXT }),
];
export const CREDIT_TEXT = "Credit balance is too low";
export const outOfCredit = () => [
  creditNotice(),
  result({ is_error: true, stop_reason: "stop_sequence", api_error_status: 400, total_cost_usd: 0, result: CREDIT_TEXT }),
];
export const SIGN_IN_TEXT = "Invalid API key \u00B7 Fix external API key";
export const signInFailure = () => [
  synthetic(SIGN_IN_TEXT, {}, { error: "authentication_failed", api_error_status: 401 }),
  result({ is_error: true, stop_reason: "stop_sequence", api_error_status: 401, total_cost_usd: 0, result: SIGN_IN_TEXT }),
];
/** `resume` named a session that is gone. No message comes before it, and the runners start the turn again. */
export const staleResumeResult = () =>
  result({
    is_error: true,
    subtype: "error_during_execution",
    stop_reason: null,
    errors: ["No conversation found with session ID: 00000000-0000-4000-8000-000000000000"],
  });

/** What the SDK iterator throws after an `is_error` result once the input is closed (always, for a string prompt). */
export const errorResultEcho = (text: string) => new Error(`Claude Code returned an error result: ${text}`);
