// How a hosted chat turn ended, read ONE way for both chat runners (#14551). A turn that the model refused or cut used to be
// announced as "finished", with the vendor's own text as the answer.
//
// Measured on agent-sdk 0.3.354 / CLI 2.1.354 against a local mock; the frames are in test/helpers/chat-turn-frames.ts:
//  - refused: a `<synthetic>` assistant message with `stop_reason: "refusal"`, then an `is_error` result with the same stop.
//  - cut: a `<synthetic>` assistant message with `error: "max_output_tokens"`, then an `is_error` result whose `stop_reason`
//    is "stop_sequence". Only the message says why.
//  - cut, with `maxBudgetUsd` reached too: NO message, and an `error_max_budget_usd` result with `stop_reason: "max_tokens"`.
//    Four full answers cost more than the legacy runner's $5, so there this is the usual form.
// So the vendor message is hidden when it arrives, and the runner sends our copy when the result does.

import { AGENT_DEFAULT_MODEL } from "./agent-model-defaults";
import { refusalCategory, safeStopReason } from "./anthropic-stop-report";
import type { ClaudeCostSource } from "./claude-cost-marker";
import { reportSilentFallback, warnSilentFallback } from "./observability";

export const CHAT_TURN_STOP_FEATURE = "hosted-chat";
export const CHAT_TURN_STOP_OP = "chat-turn-stop";

export type ChatTurnOutcome = "refused" | "cut" | "rejected" | "capped" | "fallback";

export interface ChatTurnEnd {
  /** Null for an ordinary turn, and for a failure that is none of the five (an overloaded API, for example). */
  outcome: ChatTurnOutcome | null;
  /** The turn did not finish, so it must not be announced as finished. */
  failed: boolean;
  /**
   * The model the turn was asked to run on: after a refusal fallback, the model that refused. The cost marker and the event
   * tag both use it, so failures and turns are counted under the same model. Null when no message named one.
   */
  model: string | null;
  stopReason: string;
  category: string | null;
  /** The CLI moved the turn to its fallback model, whatever the outcome. */
  fellBack: boolean;
}

export interface ChatTurnTracker {
  /** Feed every SDK message. True when it is the vendor's text for a refused or cut turn, which must not be shown. */
  observe(message: unknown): boolean;
  /** Read the turn's end from its result message, and start the next turn. */
  settle(result: unknown): ChatTurnEnd;
}

type Fields = Record<string, unknown>;

function fields(value: unknown): Fields {
  return typeof value === "object" && value !== null ? (value as Fields) : {};
}

const CUT_STOPS: ReadonlySet<string> = new Set(["max_tokens", "model_context_window_exceeded"]);

interface TurnFacts {
  answeredBy: string | null;
  fallbackFrom: string | null;
  category: string | null;
  /** The real stop reason, from the vendor message. */
  noticeStop: string | null;
  billing: boolean;
}

function newTurn(): TurnFacts {
  return { answeredBy: null, fallbackFrom: null, category: null, noticeStop: null, billing: false };
}

export function createChatTurnTracker(): ChatTurnTracker {
  let sessionModel: string | null = null;
  let turn = newTurn();

  function observeAssistant(msg: Fields): boolean {
    const inner = fields(msg.message);
    if (inner.model !== "<synthetic>") {
      if (typeof inner.model === "string") turn.answeredBy ??= inner.model;
      return false;
    }
    if (msg.error === "billing_error") turn.billing = true;
    if (inner.stop_reason === "refusal") {
      turn.noticeStop = "refusal";
      turn.category = refusalCategory("refusal", inner.stop_details) ?? turn.category;
      return true;
    }
    if (msg.error === "max_output_tokens") {
      turn.noticeStop =
        fields(msg.api_error_params).cut === "context_window" ? "model_context_window_exceeded" : "max_tokens";
      return true;
    }
    return false;
  }

  return {
    observe(message) {
      const msg = fields(message);
      // A subagent's messages say nothing about how the turn itself ends.
      if (typeof msg.parent_tool_use_id === "string") return false;
      if (msg.type === "assistant") return observeAssistant(msg);
      if (msg.type !== "system") return false;
      if (msg.subtype === "init" && typeof msg.model === "string") sessionModel = msg.model;
      if (msg.subtype === "model_refusal_fallback" && msg.scope !== "local") {
        turn.fallbackFrom = typeof msg.original_model === "string" ? msg.original_model : sessionModel;
        turn.category = refusalCategory("refusal", { category: msg.api_refusal_category });
      }
      return false;
    },
    settle(result) {
      const res = fields(result);
      const { answeredBy, fallbackFrom, category, noticeStop, billing } = turn;
      turn = newTurn();

      const isError = res.is_error === true;
      const fellBack = fallbackFrom !== null;
      const model = fallbackFrom ?? answeredBy ?? sessionModel;
      const stop = safeStopReason((isError ? noticeStop : null) ?? res.stop_reason);
      const end = (outcome: ChatTurnOutcome | null, stopReason: string, cat: string | null = null): ChatTurnEnd => ({
        outcome,
        failed: isError || outcome === "refused" || outcome === "cut",
        model,
        stopReason,
        category: cat,
        fellBack,
      });

      if (stop === "refusal") return end("refused", stop, category);
      // Before the budget: a cut answer that also reached it is still a cut answer to the founder.
      if (CUT_STOPS.has(stop)) return end("cut", stop);
      if (isError && res.subtype === "error_max_budget_usd") return end("capped", stop);
      // The result of a rejected request says "stop_sequence", which describes the CLI's message, not the API.
      if (isError && res.api_error_status === 400 && !billing) return end("rejected", "unknown");
      if (!isError && fellBack) return end("fallback", "refusal", category);
      return end(null, stop);
    },
  };
}

const STOPPED_TURN_COPY = {
  refused: "Claude declined this request. Work done before this point is kept. Try rewording your message.",
  cut: "This answer was too long and was cut off. Work done before this point is kept. Ask for a smaller part of it.",
} as const;

/** What the founder reads instead of the vendor's text. Null for an outcome without its own copy. */
export function stoppedTurnCopy(outcome: ChatTurnOutcome | null): string | null {
  return outcome === "refused" || outcome === "cut" ? STOPPED_TURN_COPY[outcome] : null;
}

/** The partial answer, if any, followed by our copy. */
export function withStoppedTurnCopy(partial: string, copy: string): string {
  return partial.trim() === "" ? copy : `${partial}\n\n${copy}`;
}

/** Outcomes that count as failures of the model. A cap or a completed fallback is worth a look, not an error. */
const MODEL_FAILURES: ReadonlySet<ChatTurnOutcome> = new Set<ChatTurnOutcome>(["refused", "cut", "rejected"]);

/**
 * Report one turn. MESSAGE PATH ON PURPOSE (`err` is null): on the Error path the event loses its tags, see the header of
 * spawn-dead-letter.ts. Tags hold closed-list values only, never vendor text; the outcome is in the message because Sentry
 * groups message events by it.
 */
export function reportChatTurnStop(args: {
  outcome: ChatTurnOutcome;
  stopReason: string;
  category: string | null;
  model: string | null;
  runner: Extract<ClaudeCostSource, "agent-runner" | "cc-soleur-go">;
  conversationId: string;
  /** Other things that were true of the same turn, which gets no second event. */
  also?: Readonly<{ capped?: boolean; fellBack?: boolean }>;
}): void {
  const { outcome, category, model } = args;
  const emit = MODEL_FAILURES.has(outcome) ? reportSilentFallback : warnSilentFallback;
  emit(null, {
    feature: CHAT_TURN_STOP_FEATURE,
    op: CHAT_TURN_STOP_OP,
    message: `hosted chat turn did not end normally: ${outcome}`,
    tags: {
      outcome,
      stop_reason: safeStopReason(args.stopReason),
      ...(category !== null ? { category } : {}),
      model: model === null ? "unknown" : model === AGENT_DEFAULT_MODEL ? AGENT_DEFAULT_MODEL : "other",
      runner: args.runner,
    },
    extra: { conversationId: args.conversationId, ...args.also },
  });
}

/**
 * The SDK iterator throws the vendor's text again after an `is_error` result, once its input is closed. With a string prompt
 * (the legacy runner) that is always.
 */
export function isErrorResultEcho(err: unknown): boolean {
  return err instanceof Error && err.message.startsWith("Claude Code returned an error result");
}
