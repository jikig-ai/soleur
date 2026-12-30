// How a hosted chat turn ended, read ONE way for both chat runners (#14551). A turn that the model refused or cut used to be
// announced as "finished", with the vendor's own text as the answer.
//
// Measured on agent-sdk 0.3.354 / CLI 2.1.354 against a local mock; the frames are in test/helpers/chat-turn-frames.ts:
//  - refused: a `<synthetic>` assistant message with `stop_reason: "refusal"`, then an `is_error` result with the same stop.
//  - cut: a `<synthetic>` assistant message with `error: "max_output_tokens"`, then an `is_error` result whose `stop_reason`
//    is "stop_sequence". Only the message says why.
//  - cut, with `maxBudgetUsd` reached too: NO message, and an `error_max_budget_usd` result with `stop_reason: "max_tokens"`.
//    Four full answers cost more than the legacy runner's $5, so there this is the usual form.
//  - an API error: a `<synthetic>` assistant message with `api_error_status`, then an `is_error` result with the same status.
// So the vendor message is hidden when it arrives, and the runner sends our copy when the result does. Our log gets the text.
//
// Not hidden: what the founder must settle with Anthropic (sign-in, credit, their own usage limit). That text is shown under the
// partial answer, and is not an outcome of the model. With a shared key (`lease.delegationId`) the account is a colleague's in the
// same workspace; the text is the same.
//
// Before it gives up, the CLI recovers inside the turn, up to three times after a cut and twice after a refusal. It puts its own
// instruction to the model into the conversation as a synthetic user message, which must not be shown either. The next text goes
// on where a cut one stopped, or replaces a refused one. The last refused text stays, with our copy under it.

import { matchAgentAuthFailure } from "./agent-auth-match";
import { AGENT_DEFAULT_MODEL } from "./agent-model-defaults";
import { refusalCategory, safeStopReason } from "./anthropic-stop-report";
import type { ClaudeCostSource } from "./claude-cost-marker";
import { SDK_STALE_RESUME_SESSION_ID } from "./claude-error-signatures";
import { createChildLogger } from "./logger";
import { reportSilentFallback, warnSilentFallback } from "./observability";

export const CHAT_TURN_STOP_FEATURE = "hosted-chat";
export const CHAT_TURN_STOP_OP = "chat-turn-stop";

export type ChatTurnOutcome = "refused" | "cut" | "rejected" | "capped" | "errored" | "fallback";
/** What the founder must settle with Anthropic before a new turn can run. */
export type ChatTurnAccountStop = "sign_in" | "billing" | "usage_limit";
export type ChatTurnApiStatus = "403" | "404" | "429" | "5xx" | "other";

export interface ChatTurnEnd {
  /** Null for an ordinary turn, for an `account` stop, and for a `resume` of a session that is gone, which the runner retries. */
  outcome: ChatTurnOutcome | null;
  account: ChatTurnAccountStop | null;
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
  /** Only for `errored`. 403 and 404 mean that the key has no access to the model; any other 403 or 404 is `other`. */
  apiStatus: ChatTurnApiStatus | null;
  /** The hidden text of a rejected or errored turn. For our log only: never for the founder or for Sentry. */
  vendorText: string | null;
}

export interface ChatTurnTracker {
  /** Feed every SDK message. True when it is the vendor's text about a turn that stopped, which must not be shown. */
  observe(message: unknown): boolean;
  /**
   * Add text of the message that was observed last. Returns what the bubble shows now: this text, after the part it goes on from.
   * `lead` goes ahead of a text that starts the bubble, and is left out of one that goes on.
   */
  addText(text: string, lead?: string): string;
  /** What the bubble shows, without text that a retry replaced. */
  bubble(): string;
  /** All text of this turn, without text that a retry replaced. */
  allText(): string;
  /** Read the turn's end from its result message, and start the next turn. */
  settle(result: unknown): ChatTurnEnd;
}

type Fields = Record<string, unknown>;

function fields(value: unknown): Fields {
  return typeof value === "object" && value !== null ? (value as Fields) : {};
}

/** The CLI's instruction after a cut. It carries no field that says so. Pinned by claude-cli-pin-knows-models.test.ts. */
export const RESUME_INSTRUCTION = "Output token limit hit.";

/** The text of a user message that the CLI wrote itself, or null. Tool results are user messages too. */
function cliInstruction(msg: Fields): string | null {
  if (msg.type !== "user" || msg.isSynthetic !== true || msg.tool_use_result !== undefined) return null;
  const { content } = fields(msg.message);
  if (typeof content === "string") return content;
  if (!Array.isArray(content) || content.some((b) => fields(b).type === "tool_result")) return null;
  const text = content.map((b) => fields(b).text).filter((t) => typeof t === "string").join("");
  return text === "" ? null : text;
}

const CUT_STOPS: ReadonlySet<string> = new Set(["max_tokens", "model_context_window_exceeded"]);

/** The same match as `classifyLiveRejection` in agent-on-spawn-requested.ts. */
const USAGE_LIMIT_TEXT = /specified API usage limits/i;
const BILLING_ERRORS: ReadonlySet<unknown> = new Set(["billing_error", "oauth_org_not_allowed", "account_on_hold", "verification_required"]);

/** `msg` is a message or a result, `text` what the CLI itself wrote in it. */
function accountStop(msg: Fields, text: string): ChatTurnAccountStop | null {
  const status = msg.api_error_status;
  if (BILLING_ERRORS.has(msg.error) || status === 402) return "billing";
  // The CLI gives every 403 the sign-in code. One without a sign-in text is a model or an API that the key may not use, but for
  // a revoked token.
  const signIn = matchAgentAuthFailure(msg);
  const forbidden = signIn === "structured" && status === 403 && msg.api_error !== "token_revoked";
  if ((signIn !== null && !forbidden) || status === 401) return "sign_in";
  return USAGE_LIMIT_TEXT.test(text) ? "usage_limit" : null;
}

/**
 * True when the API refused the model itself. The text must name the model of the session. The CLI writes that text for every
 * 404, also one from a proxy, and does not pass the API's own on; there the error type is what tells them apart.
 */
function modelRefused(msg: Fields, text: string, model: string | null): boolean {
  const type = msg.api_error_status === 404 ? "not_found_error" : msg.api_error_status === 403 ? "permission_error" : null;
  return type !== null && msg.api_error_type === type && model !== null && text.includes(model);
}

function apiStatusTag(status: unknown, lostModel: boolean): ChatTurnApiStatus {
  if (status === 429 || (lostModel && (status === 403 || status === 404))) return `${status}`;
  return typeof status === "number" && status >= 500 ? "5xx" : "other";
}

function textOf(message: Fields): string {
  const blocks: unknown[] = Array.isArray(message.content) ? message.content : [];
  return blocks.map((b) => fields(b).text).filter((t) => typeof t === "string").join("");
}

interface TurnFacts {
  answeredBy: string | null;
  fallbackFrom: string | null;
  category: string | null;
  /** The real stop reason, from the vendor message. */
  noticeStop: string | null;
  account: ChatTurnAccountStop | null;
  lostModel: boolean;
  vendorText: string | null;
  texts: { uuid: unknown; messageId: unknown; text: string; goesOn: boolean }[];
  /** The next text goes on where the last one was cut. */
  resumed: boolean;
}

function newTurn(): TurnFacts {
  return {
    answeredBy: null,
    fallbackFrom: null,
    category: null,
    noticeStop: null,
    account: null,
    lostModel: false,
    vendorText: null,
    texts: [],
    resumed: false,
  };
}

export function createChatTurnTracker(): ChatTurnTracker {
  let sessionModel: string | null = null;
  let turn = newTurn();
  let current: { uuid: unknown; messageId: unknown } = { uuid: undefined, messageId: undefined };
  let currentIsAccountNotice = false;

  function withdraw(uuids: unknown, messageId?: unknown): void {
    const gone = new Set<unknown>(Array.isArray(uuids) ? uuids : []);
    turn.texts = turn.texts.filter((t) => !gone.has(t.uuid) && (messageId === undefined || t.messageId !== messageId));
  }

  function bubble(): string {
    const start = turn.texts.findLastIndex((t) => !t.goesOn);
    return turn.texts.slice(Math.max(start, 0)).map((t) => t.text).join("");
  }

  function observeAssistant(msg: Fields): boolean {
    const inner = fields(msg.message);
    const synthetic = inner.model === "<synthetic>";
    const text = synthetic ? textOf(inner) : "";
    const account = accountStop(msg, text);
    if (account !== null) {
      turn.account ??= account;
      currentIsAccountNotice = true;
      return false;
    }
    if (!synthetic) {
      if (typeof inner.model === "string") turn.answeredBy ??= inner.model;
      return false;
    }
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
    if (msg.is_api_error_message !== true && typeof msg.error !== "string") return false;
    turn.vendorText = text;
    turn.lostModel = modelRefused(msg, text, sessionModel);
    return true;
  }

  return {
    observe(message) {
      const msg = fields(message);
      const instruction = cliInstruction(msg);
      if (msg.type === "assistant") {
        current = { uuid: msg.uuid, messageId: fields(msg.message).id };
        currentIsAccountNotice = false;
        withdraw(msg.supersedes);
      }
      if (instruction !== null && typeof msg.parent_tool_use_id !== "string") {
        if (msg.refusal_retry === true) withdraw([], msg.refused_message_id);
        turn.resumed = instruction.startsWith(RESUME_INSTRUCTION);
      }
      if (instruction !== null) return true;
      // A subagent's messages say nothing about how the turn itself ends.
      if (typeof msg.parent_tool_use_id === "string") return false;
      if (msg.type === "assistant") return observeAssistant(msg);
      if (msg.type !== "system") return false;
      if (msg.subtype === "init" && typeof msg.model === "string") sessionModel = msg.model;
      if (msg.subtype === "model_refusal_fallback" && msg.scope !== "local") {
        turn.fallbackFrom = typeof msg.original_model === "string" ? msg.original_model : sessionModel;
        turn.category = refusalCategory("refusal", { category: msg.api_refusal_category });
        withdraw(msg.retracted_message_uuids);
      }
      return false;
    },
    addText(text, lead = "") {
      // A turn can be cut before its first text: that text then goes on from nothing, and starts the bubble.
      const begun = bubble() !== "";
      const under = begun && currentIsAccountNotice;
      const goesOn = under || (begun && turn.resumed);
      turn.texts.push({ ...current, text: `${under ? "\n\n" : ""}${goesOn ? "" : lead}${text}`, goesOn });
      turn.resumed = false;
      return bubble();
    },
    bubble,
    allText: () => turn.texts.map((t) => t.text).join(""),
    settle(result) {
      const res = fields(result);
      const { answeredBy, fallbackFrom, category, noticeStop, lostModel } = turn;
      const isError = res.is_error === true;
      const resultText = typeof res.result === "string" ? res.result : Array.isArray(res.errors) ? res.errors.join("; ") : "";
      const account = turn.account ?? (isError ? accountStop(res, resultText) : null);
      const vendorText = turn.vendorText ?? resultText;
      turn = newTurn();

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
        account: outcome === null ? account : null,
        apiStatus: outcome === "errored" ? apiStatusTag(res.api_error_status, lostModel) : null,
        vendorText: outcome === "rejected" || outcome === "errored" ? vendorText : null,
      });

      if (stop === "refusal") return end("refused", stop, category);
      // Before the budget: a cut answer that also reached it is still a cut answer to the founder.
      if (CUT_STOPS.has(stop)) return end("cut", stop);
      if (isError && res.subtype === "error_max_budget_usd") return end("capped", stop);
      // The result of a rejected request says "stop_sequence", which describes the CLI's message, not the API.
      if (isError && account === null) {
        if (res.api_error_status === 400) return end("rejected", "unknown");
        if (!resultText.includes(SDK_STALE_RESUME_SESSION_ID)) return end("errored", "unknown");
      }
      if (!isError && fellBack) return end("fallback", "refusal", category);
      return end(null, stop);
    },
  };
}

const FAILED_COPY =
  "Something went wrong and this answer could not be finished. Work done before this point is kept. Try again. If it happens again, start a new conversation.";
const FULL_CONVERSATION_COPY =
  "This conversation is now too long to continue, so the answer was cut off. Work done before this point is kept. Start a new conversation to go on.";

export type ChatTurnEndStatus = "waiting_for_user" | "failed";

/**
 * What each outcome does. `level` is the Sentry level: a cap or a completed fallback is worth a look, not an error. `status` is
 * the conversation's status in the Command Center; null keeps what an ordinary turn does. Texts and statuses: CPO, 2026-12-28.
 */
const OUTCOMES: Readonly<
  Record<ChatTurnOutcome, { level: "error" | "warning"; copy: string | null; status: ChatTurnEndStatus | null }>
> = {
  refused: {
    level: "error",
    copy: "Claude declined this request. Work done before this point is kept. Try rewording your message.",
    status: "waiting_for_user",
  },
  cut: {
    level: "error",
    copy: "This answer was too long and was cut off. Work done before this point is kept. Ask for a smaller part of it.",
    status: "waiting_for_user",
  },
  capped: {
    level: "warning",
    copy: "This request reached Soleur's cost limit and was stopped. Work done before this point is kept. Send a new message to go on, or ask for a smaller part.",
    status: "waiting_for_user",
  },
  rejected: { level: "error", copy: FAILED_COPY, status: "failed" },
  errored: { level: "warning", copy: FAILED_COPY, status: "failed" },
  fallback: { level: "warning", copy: null, status: null },
};

/** What the founder reads instead of the vendor's text. Null for an outcome without its own copy. */
export function stoppedTurnCopy(outcome: ChatTurnOutcome | null, stopReason?: string): string | null {
  if (outcome === null) return null;
  return outcome === "cut" && stopReason === "model_context_window_exceeded" ? FULL_CONVERSATION_COPY : OUTCOMES[outcome].copy;
}

/** The status that the turn leaves its conversation in, or null for what an ordinary turn does. */
export function chatTurnEndStatus(end: Pick<ChatTurnEnd, "outcome" | "account">): ChatTurnEndStatus | null {
  if (end.outcome !== null) return OUTCOMES[end.outcome].status;
  return end.account === null ? null : "failed";
}

/** True when a founder who has left the conversation is told. Not for a sign-in failure, which has its own card. */
export function chatTurnStopped(end: Pick<ChatTurnEnd, "outcome" | "account">): boolean {
  return chatTurnEndStatus(end) !== null && end.account !== "sign_in";
}

/** The partial answer, if any, followed by our copy. */
export function withStoppedTurnCopy(partial: string, copy: string): string {
  return partial.trim() === "" ? copy : `${partial}\n\n${copy}`;
}

const VENDOR_TEXT_LOG_CHARS = 500;

/**
 * Report one turn. MESSAGE PATH ON PURPOSE (`err` is null): on the Error path the event loses its tags, see the header of
 * spawn-dead-letter.ts. Tags hold closed-list values only, never vendor text; the outcome is in the message because Sentry
 * groups message events by it. The vendor's text goes to our log at INFO: the logger copies WARN and above to Sentry.
 */
export function reportChatTurnStop(args: {
  outcome: ChatTurnOutcome;
  stopReason: string;
  category: string | null;
  model: string | null;
  runner: Extract<ClaudeCostSource, "agent-runner" | "cc-soleur-go">;
  conversationId: string;
  apiStatus?: ChatTurnApiStatus | null;
  vendorText?: string | null;
  /** Other things that were true of the same turn, which gets no second event. */
  also?: Readonly<{ capped?: boolean; fellBack?: boolean; /** The turn that picks a chapter of a large PDF. */ routing?: boolean; /** What stopped it at Soleur's own account. */ ownAccount?: ChatTurnAccountStop }>;
}): void {
  const { outcome, category, model, vendorText } = args;
  const { routing, ...also } = args.also ?? {};
  const apiStatus = outcome === "errored" ? (args.apiStatus ?? "other") : null;
  if (vendorText) {
    createChildLogger("chat-turn-stop").info(
      { conversationId: args.conversationId, outcome, apiStatus, vendorText: vendorText.slice(0, VENDOR_TEXT_LOG_CHARS) },
      "hosted chat turn stopped: the vendor's text",
    );
  }
  // The key lost access to the model: nothing gets better by itself, unlike a busy API.
  const lostAccess = apiStatus === "403" || apiStatus === "404";
  const emit = OUTCOMES[outcome].level === "error" || lostAccess ? reportSilentFallback : warnSilentFallback;
  emit(null, {
    feature: CHAT_TURN_STOP_FEATURE,
    op: CHAT_TURN_STOP_OP,
    message: `hosted chat turn did not end normally: ${outcome}`,
    tags: {
      outcome,
      stop_reason: safeStopReason(args.stopReason),
      ...(category !== null ? { category } : {}),
      ...(apiStatus !== null ? { api_status: apiStatus } : {}),
      model: model === null ? "unknown" : model === AGENT_DEFAULT_MODEL ? AGENT_DEFAULT_MODEL : "other",
      runner: args.runner,
      ...(routing ? { routing: "true" } : {}),
    },
    extra: { conversationId: args.conversationId, ...also },
  });
}

/**
 * The SDK iterator throws the vendor's text again after an `is_error` result, once its input is closed. With a string prompt
 * (the legacy runner) that is always.
 */
export function isErrorResultEcho(err: unknown): boolean {
  return err instanceof Error && err.message.startsWith("Claude Code returned an error result");
}
