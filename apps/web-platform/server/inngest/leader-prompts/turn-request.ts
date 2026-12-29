// The one builder of a leader turn's Messages request. Pure and env-free, so the model
// comparison can import it without the Inngest keys that the handler needs.

import type Anthropic from "@anthropic-ai/sdk";

import { LEADER_MAX_TOKENS, type AnthropicToolDef, type LeaderEffort } from "./constants";

/** What `pin-leader-prompt` memoizes: the prompt-side input of every turn of one run (ADR-042 §I4). */
export interface LeaderPromptPin {
  systemPrompt: string;
  tools: AnthropicToolDef[];
  promptVersion: string;
  /** The first user message, already rendered. */
  userPrompt: string;
}

/**
 * Build one turn's request.
 *
 * @param pin - The run's pinned prompt. Changing `system`, `tools` or an earlier message
 *   between turns fails the API's history check; `model`, `effort` and `max_tokens` may change.
 * @param model - A string, not `AnthropicModelId`: the comparison also runs the model that
 *   the union does not hold.
 * @param effort - `null` sends no `output_config`.
 * @param messages - The whole conversation, starting with `pin.userPrompt`.
 */
export function buildLeaderTurnRequest(
  pin: LeaderPromptPin,
  model: string,
  effort: LeaderEffort | null,
  messages: Anthropic.MessageParam[],
): Anthropic.MessageCreateParamsNonStreaming {
  return {
    model,
    max_tokens: LEADER_MAX_TOKENS,
    // Automatic caching: the API places this breakpoint on the last cacheable block and
    // advances it every turn, so calls 2..N read the conversation so far from cache. It uses
    // 1 of the request's 4 breakpoint slots. 5-minute default TTL on purpose; MODEL_PRICING's
    // cache-write rate assumes it.
    cache_control: { type: "ephemeral" },
    system: [
      {
        type: "text",
        text: pin.systemPrompt,
        // The single explicit marker. Tools render before system, so it covers the tool
        // definitions too; it is inert until tools + system exceed the model's minimum
        // cacheable length. Do NOT add per-tool markers: with this marker and the automatic
        // one, 3 or more tools exceed the 4-breakpoint cap and the request 400s.
        cache_control: { type: "ephemeral" },
      },
    ],
    tools: pin.tools,
    messages,
    ...(effort === null ? {} : { output_config: { effort } }),
  };
}
