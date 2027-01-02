"use client";

import React, { useState, useRef, useEffect, useCallback, useMemo } from "react";
import { useSearchParams, usePathname } from "next/navigation";
import { usePendingRouter } from "@/hooks/use-pending-router";
import { NavLink } from "@/components/ui/nav-link";
import { useWebSocket, type ApprovalDecideInput } from "@/lib/ws-client";
import type { ConversationContext, AttachmentRef } from "@/lib/types";
import { ErrorCard } from "@/components/ui/error-card";
import { DelegationErrorCard, isDelegationError } from "@/components/chat/delegation-error-card";
import type { DomainLeaderId } from "@/server/domain-leaders";
import { ChatInput } from "@/components/chat/chat-input";
import { AtMentionDropdown } from "@/components/chat/at-mention-dropdown";
import { useTeamNames } from "@/hooks/use-team-names";
import { useActiveRepo } from "@/hooks/use-active-repo";
import {
  CONVERSATION_ACTIVITY_EVENT,
  CONVERSATION_CREATED_EVENT,
} from "@/hooks/use-conversations";
import { NotificationPrompt } from "@/components/chat/notification-prompt";
import { getPendingFiles, clearPendingFiles, setPendingFiles } from "@/lib/pending-attachments";
import { uploadPendingFiles } from "@/lib/upload-attachments";
import { runFirstRunSend } from "@/lib/first-run-send";
import { MessageBubble } from "@/components/chat/message-bubble";
import { ReviewGateCard } from "@/components/chat/review-gate-card";
import type { RefusalContext } from "@/components/chat/refused-send-notice";
import { ApprovalRequestCard, type ApprovalDecideReply } from "@/components/chat/approval-request-card";
import { hasNewerPendingRequest } from "@/lib/approval-card-state";
import { StatusIndicator } from "@/components/chat/status-indicator";
import { AutoRunChip } from "@/components/chat/auto-run-chip";
import { AutonomousDisclosureBanner } from "@/components/chat/autonomous-disclosure-banner";
import { SubagentGroup } from "@/components/chat/subagent-group";
import { InteractivePromptCard } from "@/components/chat/interactive-prompt-card";
import { WorkflowLifecycleBar } from "@/components/chat/workflow-lifecycle-bar";
import { ToolUseChip } from "@/components/chat/tool-use-chip";
import { RoutedLeadersStrip } from "@/components/chat/routed-leaders-strip";
import { CohortMissingReplyMarker } from "@/components/chat/cohort-missing-reply-marker";
import { DebugStreamPanel } from "@/components/chat/debug-stream-panel";
import { TurnSummaryBubble } from "@/components/chat/turn-summary-bubble";
import { TaskCompletedCard } from "@/components/chat/task-completed-card";
import { ActivityTrail } from "@/components/chat/activity-trail";
import { useOptionalFeatureFlag } from "@/components/feature-flags/provider";
import { CC_ROUTER_LEADER_ID } from "@/lib/cc-router-id";
import {
  isAuthModeErrorCode,
  isOpencodeRefusalErrorCode,
} from "@/lib/types";
import { OpencodeRefusalBanner } from "@/components/chat/opencode-refusal-banner";
import type {
  InteractivePromptResponsePayload,
  InteractivePromptPayload,
  WorkspaceStorageNoticeVariant,
} from "@/lib/types";
import type {
  ChatInteractivePromptMessage,
  ChatDebugEventMessage,
} from "@/lib/chat-state-machine";
import { deriveReconnectView, resolveStorageNoticeIndex } from "@/lib/chat-state-machine";
import {
  CONTEXT_RESET_COPY,
  RECONNECT_STRIP_STALE_WORKSPACE_COPY,
  WORKSPACE_STORAGE_NOTICE_COPY,
} from "@/components/chat/chat-copy";
import { workflowEndedCopy } from "@/lib/workflow-ended-copy";
import { Button } from "@/components/ui/button";

export type ChatSurfaceVariant = "full" | "sidebar";

/** #5282 — auto-dismiss window for the transient State-4 "workspace restored"
 *  notice. State 4 is a derived render affordance, not a reducer phase. */
const RESUMED_NOTICE_MS = 4000;

/**
 * #13891 (keyward B-3) — the quiet in-chat workspace storage card. A status, not an error: it renders inside the
 * always-mounted `role="status"` / `aria-live="polite"` region (never `role="alert"`); no icon, no control, no warning
 * colour; the title is a `<p>`, not a heading. Classes are the `context_reset` card's plus `flex flex-col gap-1`
 * (implementation brief section 2).
 */
function WorkspaceStorageNoticeCard({ variant }: { variant: WorkspaceStorageNoticeVariant }) {
  const copy = WORKSPACE_STORAGE_NOTICE_COPY[variant];
  return (
    <div
      data-message-type="workspace_storage_notice"
      className="flex flex-col gap-1 rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/40 px-4 py-3"
    >
      <p className="text-sm font-medium text-soleur-text-primary">{copy.title}</p>
      <p className="text-sm text-soleur-text-secondary">{copy.body}</p>
    </div>
  );
}

/** Card title, the oauth-scheme action relabel, and the credential noun for a
 *  chat error. The oauth scheme names a "token"; everything else a "key". */
function credentialCardCopy(e: {
  code: string;
  credentialScheme?: string;
}): { title: string; actionLabel?: string; noun: "token" | "key" } {
  const oauth = e.code === "key_invalid" && e.credentialScheme === "oauth_token";
  if (oauth) return { title: "Claude Sign-in Failed", actionLabel: "Update token", noun: "token" };
  switch (e.code) {
    case "key_invalid":
      return { title: "Invalid API Key", noun: "key" };
    case "byok_key_missing":
      return { title: "API Key Required", noun: "key" };
    case "rate_limited":
      return { title: "Rate Limited", noun: "key" };
    case "subscription_limit":
      return { title: "Subscription Limit Reached", noun: "key" };
    // #11599 — the Settings control's own term. Not a credential block (`noun` is read only when `credentialBlocked`).
    case "auth_mode_unresolved":
    case "auth_mode_unavailable":
      return { title: "Authentication Mode Unavailable", noun: "key" };
    default:
      return { title: "Connection Error", noun: "key" };
  }
}

/**
 * Stage 4 review F6: typed render helper for `<InteractivePromptCard>`.
 * Replaces the prior `payload={msg.promptPayload as any}` /
 * `selectedResponse={msg.selectedResponse as any}` casts at the call site
 * with a per-kind switch that narrows the discriminated `{kind, payload}`
 * couple at the boundary. Each branch passes congruent shapes — TS now
 * tracks the union end-to-end.
 */
function renderInteractivePromptCard(
  msg: ChatInteractivePromptMessage,
  onRespond: (response: InteractivePromptResponsePayload) => boolean,
  refusal: RefusalContext,
  resetKey: number,
): React.ReactNode {
  switch (msg.promptKind) {
    case "ask_user":
      return (
        <InteractivePromptCard
          promptId={msg.promptId}
          conversationId={msg.conversationId}
          kind="ask_user"
          payload={msg.promptPayload as Extract<InteractivePromptPayload, { kind: "ask_user" }>["payload"]}
          resolved={msg.resolved}
          selectedResponse={msg.selectedResponse}
          onRespond={onRespond}
          refusal={refusal}
          resetKey={resetKey}
        />
      );
    case "plan_preview":
      return (
        <InteractivePromptCard
          promptId={msg.promptId}
          conversationId={msg.conversationId}
          kind="plan_preview"
          payload={msg.promptPayload as Extract<InteractivePromptPayload, { kind: "plan_preview" }>["payload"]}
          resolved={msg.resolved}
          selectedResponse={msg.selectedResponse}
          onRespond={onRespond}
          refusal={refusal}
          resetKey={resetKey}
        />
      );
    case "diff":
      return (
        <InteractivePromptCard
          promptId={msg.promptId}
          conversationId={msg.conversationId}
          kind="diff"
          payload={msg.promptPayload as Extract<InteractivePromptPayload, { kind: "diff" }>["payload"]}
          resolved={msg.resolved}
          selectedResponse={msg.selectedResponse}
          onRespond={onRespond}
          refusal={refusal}
          resetKey={resetKey}
        />
      );
    case "bash_approval":
      return (
        <InteractivePromptCard
          promptId={msg.promptId}
          conversationId={msg.conversationId}
          kind="bash_approval"
          payload={msg.promptPayload as Extract<InteractivePromptPayload, { kind: "bash_approval" }>["payload"]}
          resolved={msg.resolved}
          selectedResponse={msg.selectedResponse}
          onRespond={onRespond}
          refusal={refusal}
          resetKey={resetKey}
        />
      );
    case "todo_write":
      return (
        <InteractivePromptCard
          promptId={msg.promptId}
          conversationId={msg.conversationId}
          kind="todo_write"
          payload={msg.promptPayload as Extract<InteractivePromptPayload, { kind: "todo_write" }>["payload"]}
          resolved={msg.resolved}
          selectedResponse={msg.selectedResponse}
          onRespond={onRespond}
          refusal={refusal}
          resetKey={resetKey}
        />
      );
    case "notebook_edit":
      return (
        <InteractivePromptCard
          promptId={msg.promptId}
          conversationId={msg.conversationId}
          kind="notebook_edit"
          payload={msg.promptPayload as Extract<InteractivePromptPayload, { kind: "notebook_edit" }>["payload"]}
          resolved={msg.resolved}
          selectedResponse={msg.selectedResponse}
          onRespond={onRespond}
          refusal={refusal}
          resetKey={resetKey}
        />
      );
    default: {
      const _exhaustive: never = msg.promptKind;
      void _exhaustive;
      return null;
    }
  }
}

/**
 * Props only used by the sidebar variant. Grouping them behind
 * `sidebarProps?` keeps the full-variant call site (`<ChatSurface variant="full" />`)
 * from autocompleting 7 irrelevant options.
 */
export interface ChatSurfaceSidebarProps {
  /**
   * When set AND conversationId === "new", the sidebar starts a session
   * that looks up an existing (user_id, context_path) row and resumes it
   * instead of creating a fresh pending conversation.
   */
  resumeByContextPath?: string;
  onThreadResumed?: (conversationId: string, timestamp: string, messageCount: number) => void;
  onRealConversationId?: (conversationId: string) => void;
  onMessageCountChange?: (count: number) => void;
  /** Callback ref that invokes insertQuote for the KB selection-toolbar flow. */
  quoteRef?: React.MutableRefObject<((text: string) => void) | null>;
  /** Callback ref that focuses the textarea imperatively. */
  focusRef?: React.MutableRefObject<(() => void) | null>;
  /** Fires before sendMessage so sidebar callers can emit analytics (e.g.
   *  kb.chat.selection_sent when the content starts with a blockquote). */
  onBeforeSend?: (message: string) => void;
  /** Override the default placeholder — used by KB sidebar to surface ⌘⇧L. */
  placeholder?: string;
  /** Per-session storage key for the ChatInput draft (see AC5). */
  draftKey?: string;
}

export interface ChatSurfaceProps {
  conversationId: string;
  variant: ChatSurfaceVariant;
  onClose?: () => void;
  initialContext?: ConversationContext;
  /**
   * When true, defer the WS session start until the caller's async
   * `initialContext` resolves (audit M1). Lets the full-route page render the
   * chat shell immediately instead of returning null, while still delivering
   * the resolved KB context to `startSession` in one bootstrap. Defaults false
   * (no deferral) for every other call site.
   */
  contextPending?: boolean;
  /** Sidebar-only props. Ignored (shallow) when variant === "full". */
  sidebarProps?: ChatSurfaceSidebarProps;
}

export function ChatSurface({
  conversationId,
  variant,
  initialContext,
  contextPending = false,
  sidebarProps,
}: ChatSurfaceProps) {
  const {
    resumeByContextPath,
    onThreadResumed,
    onRealConversationId,
    onMessageCountChange,
    quoteRef,
    focusRef,
    onBeforeSend,
    placeholder,
    draftKey,
  } = sidebarProps ?? {};
  const searchParams = useSearchParams();
  const router = usePendingRouter();
  const pathname = usePathname();
  const leaderId = searchParams.get("leader") as DomainLeaderId | null;
  const msgParam = searchParams.get("msg");
  // #9557 — command-palette "Ask an agent about <q>" → /dashboard/chat/new?q=…
  const qParam = searchParams.get("q");

  const {
    messages,
    startSession,
    resumeSession,
    sendMessage,
    resendMessage,
    acknowledgeCodexHistoryTransfer,
    sendReviewGateResponse,
    sendApprovalDecide,
    sendAutonomousDisclosureResponse,
    sendInteractivePromptResponse,
    resolveInteractivePrompt,
    status,
    sessionConfirmed,
    hasPendingCodexHistoryTransfer,
    disconnectReason,
    lastError,
    reconnect,
    credentialBlocked,
    rebindConversationId,
    rebindRefused,
    routeSource,
    activeLeaderIds,
    usageData,
    autonomousPosture: serverAutonomousPosture,
    realConversationId,
    resumedFrom,
    workflow,
    workflowEndedAt,
    conversationCreatedAt,
    historyLoading,
    streamState,
    liveNarration,
    liveNarrationStartedAt,
    abort,
    connection,
    resumeAfterUnrecoverable,
    storageNotice,
  } = useWebSocket(conversationId);

  const { names: customNames, getDisplayName, getIconPath, loading: teamNamesLoading } = useTeamNames();

  // #5282 — reconnect state machine. `hasRetryingBubble` drives State 2 (the
  // per-message "No response yet" watchdog chip); `deriveReconnectView` gives
  // connection state precedence over it so State 1 and State 2 never co-render
  // (AC12). State 3 (`unrecoverable`) and the State-4 notice are separate
  // branches keyed directly on `connection`.
  const hasRetryingBubble = useMemo(
    () => messages.some((m) => m.retrying === true),
    [messages],
  );
  const reconnectView = deriveReconnectView({
    phase: connection.phase,
    hasRetryingBubble,
  });

  // #5282 State 4 — the derived "Continuing… · workspace restored" notice is
  // transient: shown briefly after a successful reconnect-reattach, then
  // auto-dismissed. Never shown under sticky `unrecoverable` (State 3 takes
  // precedence — enforces "no 3→4 flip" at the render layer).
  const [showResumedNotice, setShowResumedNotice] = useState(false);
  useEffect(() => {
    if (connection.phase === "unrecoverable" || connection.resumedAt === undefined) {
      setShowResumedNotice(false);
      return;
    }
    setShowResumedNotice(true);
    const t = setTimeout(() => setShowResumedNotice(false), RESUMED_NOTICE_MS);
    return () => clearTimeout(t);
  }, [connection.resumedAt, connection.phase]);

  const [sessionStarted, setSessionStarted] = useState(false);
  const [sessionStartTimeout, setSessionStartTimeout] = useState(false);
  const [dismissedErrorKey, setDismissedErrorKey] = useState<string | null>(null);
  const [sessionTimeoutDismissed, setSessionTimeoutDismissed] = useState(false);
  const prevSessionTimeoutRef = useRef(false);

  // Refusal-line lifecycle: the gate / disclosure / prompt cards clear their
  // "Couldn't send" line when this epoch changes, i.e. when the connection
  // becomes sendable again (status back to "connected", or the credential block
  // lifting) or the user hits Reconnect. A line must not outlive its condition.
  const [refusalEpoch, setRefusalEpoch] = useState(0);
  const prevSendableRef = useRef(status === "connected" && !credentialBlocked);
  useEffect(() => {
    const sendable = status === "connected" && !credentialBlocked;
    if (sendable && !prevSendableRef.current) setRefusalEpoch((e) => e + 1);
    prevSendableRef.current = sendable;
  }, [status, credentialBlocked]);

  const activeErrorKey = useMemo(
    () => (lastError ? `${lastError.code}::${lastError.message}` : null),
    [lastError],
  );

  // #11525 - `credentialBlocked` is the hook's single derived flag
  // (`isCredentialErrorCode(lastError.code)`), never re-derived here.
  // Dismissing the card does NOT unblock.
  // No error => the default copy ("key" noun); only read while an error shows.
  const cardCopy = credentialCardCopy(lastError ?? { code: "" });
  const credentialNoun = cardCopy.noun;
  // Why a refused card response was refused: a credential failure killed the run
  // that raised the question (fix the key, Reconnect, re-send) vs a plain
  // connection drop (the card is still live).
  const refusal: RefusalContext = credentialBlocked
    ? { reason: "credential", noun: credentialNoun }
    : { reason: "connection" };

  // Reconnect from a credential card/helper AND the session-start timeout card:
  // re-run the start/resume effect on the fresh socket (it resumes the captured
  // conversation, or starts one). Resetting `sessionStarted` is what lets a
  // non-refusal resume failure retry the captured id; the bare hook `reconnect`
  // would leave the effect gated off. Never auto-resends the unanswered message.
  // On a UUID surface a refused rebind retries the resume (bounded by the hook's
  // one-shot arm) rather than starting a session.
  const onSessionReconnect = () => {
    setSessionStarted(false);
    // Re-arm the session-start timeout card: both flags were set-only, so the
    // card would stick during the retry and never re-show after a dismiss. The
    // `sessionStarted` false -> true cycle restarts the 10s timer.
    setSessionStartTimeout(false);
    setSessionTimeoutDismissed(false);
    // The user acted on the recovery path: drop stale refusal lines now.
    setRefusalEpoch((e) => e + 1);
    reconnect();
  };

  // Edge-triggered: re-show the timeout card when sessionStartTimeout flips false -> true.
  useEffect(() => {
    if (!prevSessionTimeoutRef.current && sessionStartTimeout) {
      setSessionTimeoutDismissed(false);
    }
    prevSessionTimeoutRef.current = sessionStartTimeout;
  }, [sessionStartTimeout]);

  // Reset dismissedErrorKey whenever lastError clears so an identical re-fire
  // (same code+message after a reconnect that nulled lastError) is shown again.
  useEffect(() => {
    if (!lastError) {
      setDismissedErrorKey(null);
    }
  }, [lastError]);
  const [atQuery, setAtQuery] = useState("");
  const [atVisible, setAtVisible] = useState(false);
  const [atPosition, setAtPosition] = useState(0);
  const [showNotificationPrompt, setShowNotificationPrompt] = useState(false);
  const messagesEndRef = useRef<HTMLDivElement>(null);
  const insertRef = useRef<((text: string, replaceFrom: number) => void) | null>(null);

  // ── Near-bottom scroll guard + Jump-to-latest ──────────────────────────────
  // Auto-scroll only follows the stream when the user is already near the
  // bottom; scrolling up to read history must not be yanked back down. The gate
  // is a LIVE ref (not a state snapshot) so a fast token stream reads the
  // user's latest intent, not the value captured at effect-creation time.
  const messagesScrollRef = useRef<HTMLDivElement>(null);
  const nearBottomRef = useRef(true);
  const programmaticScrollRef = useRef(false);
  const [showJumpButton, setShowJumpButton] = useState(false);
  // iOS Safari overlays the on-screen keyboard without reflowing dvh
  // (interactiveWidget is Chromium-only), so lift the composer by the covered
  // height. Stays 0 on Android/desktop where the layout already reflows.
  const [keyboardInset, setKeyboardInset] = useState(0);

  const NEAR_BOTTOM_PX = 80;
  const recomputeNearBottom = useCallback(() => {
    // Skip while our own auto-scroll is in flight — its intermediate onScroll
    // events would otherwise flash the pill / flip the gate.
    if (programmaticScrollRef.current) return;
    const el = messagesScrollRef.current;
    if (!el) return;
    const distance = el.scrollHeight - el.scrollTop - el.clientHeight;
    // A non-scrollable container (empty state, short/resumed history) fires no
    // onScroll before first paint — treat it as near-bottom so auto-scroll runs
    // and the pill stays hidden.
    const scrollable = el.scrollHeight - el.clientHeight > NEAR_BOTTOM_PX;
    const near = !scrollable || distance <= NEAR_BOTTOM_PX;
    nearBottomRef.current = near;
    setShowJumpButton(!near);
  }, []);

  const scrollToLatest = useCallback((behavior: ScrollBehavior) => {
    programmaticScrollRef.current = true;
    messagesEndRef.current?.scrollIntoView({ behavior });
    requestAnimationFrame(() => {
      programmaticScrollRef.current = false;
    });
  }, []);

  const handleJumpToLatest = useCallback(() => {
    // Set the ref synchronously (not just setState) so a still-streaming turn
    // resumes following immediately, before the next render commits.
    nearBottomRef.current = true;
    setShowJumpButton(false);
    scrollToLatest("auto");
  }, [scrollToLatest]);

  const handleReviewGateResponse = useCallback(
    (gateId: string, selection: string): boolean => {
      // A dropped send (`false`) leaves the card actionable (the card shows the
      // refusal line): no notification prompt either.
      if (sendReviewGateResponse(gateId, selection) === false) return false;
      setShowNotificationPrompt(true);
      return true;
    },
    [sendReviewGateResponse],
  );

  // #4672 — the Owner's decision on a durable approval card. False = no usable answer: the card shows a static error. Never an
  // optimistic state: the card settles only from the server's answer, which the hook has applied when this resolves.
  const handleApprovalDecide = useCallback(
    async (input: ApprovalDecideInput): Promise<ApprovalDecideReply> => {
      const kind = await sendApprovalDecide(input);
      if (kind === "settled") setShowNotificationPrompt(true);
      return kind === "signed_out" ? kind : kind !== "failed";
    },
    [sendApprovalDecide],
  );

  const handleAutonomousDisclosureResponse = useCallback(
    (gateId: string, selection: string): boolean =>
      sendAutonomousDisclosureResponse(gateId, selection),
    [sendAutonomousDisclosureResponse],
  );

  // feat-bash-autonomous-default-on — persistent posture chip. The autonomous
  // posture is the SERVER-resolved truth pushed over the `autonomous_posture`
  // frame (`bashAutonomous && acked`), NOT a message-presence heuristic. A held
  // (un-acked) `autonomous_disclosure` is "Approve each", not "Auto-run on", and
  // `command_stream` / commandBlocks can appear in non-autonomous safe-bash
  // flows — so message presence cannot decide posture. `null` (pre-push) is
  // treated as "Approve each" (the safe, non-autonomous default).
  const autonomousPosture = serverAutonomousPosture ?? false;

  const handleInteractivePromptResponse = useCallback(
    (
      promptId: string,
      conversationIdArg: string,
      response: InteractivePromptResponsePayload,
    ): boolean => {
      // Send the wire frame.
      const sent = sendInteractivePromptResponse({
        type: "interactive_prompt_response",
        promptId,
        conversationId: conversationIdArg,
        ...response,
      });
      // A dropped send (`false`) leaves the card actionable (it shows the refusal line).
      if (sent === false) return false;
      // Optimistically mark the local card as resolved.
      resolveInteractivePrompt(promptId, conversationIdArg, response.response);
      return true;
    },
    [sendInteractivePromptResponse, resolveInteractivePrompt],
  );

  useEffect(() => {
    // Only follow the stream to the bottom when the user is already there.
    // Always "auto" (never "smooth"): per-token smooth-scroll is the jank
    // source, and its intermediate positions flash the Jump-to-latest pill.
    if (!nearBottomRef.current) return;
    scrollToLatest("auto");
    // #13891 — the storage card is not a message: a card that lands while idle must follow the user down too.
  }, [messages, storageNotice, scrollToLatest]);

  // Recompute the near-bottom gate on viewport changes that emit no onScroll:
  // the iOS keyboard opening (visualViewport shrinks) and any container resize.
  // The same visualViewport subscription drives the composer keyboard-lift.
  useEffect(() => {
    const vv = typeof window !== "undefined" ? window.visualViewport : null;
    const isCoarse =
      typeof window !== "undefined" &&
      (window.matchMedia?.("(pointer: coarse)").matches ?? false);

    const onViewportChange = () => {
      if (vv && isCoarse) {
        // Height the keyboard covers = layout viewport − visual viewport − any
        // upward offset. 0 on platforms that already reflow (Android/desktop).
        // Rounded so React's Object.is bail collapses the redundant sub-pixel
        // renders the iOS keyboard show/hide animation would otherwise emit.
        const covered = Math.max(0, Math.round(window.innerHeight - vv.height - vv.offsetTop));
        setKeyboardInset(covered);
      }
      recomputeNearBottom();
    };

    vv?.addEventListener("resize", onViewportChange);
    vv?.addEventListener("scroll", onViewportChange);

    let ro: ResizeObserver | undefined;
    const el = messagesScrollRef.current;
    if (el && typeof ResizeObserver !== "undefined") {
      ro = new ResizeObserver(() => recomputeNearBottom());
      ro.observe(el);
    }

    return () => {
      vv?.removeEventListener("resize", onViewportChange);
      vv?.removeEventListener("scroll", onViewportChange);
      ro?.disconnect();
    };
  }, [recomputeNearBottom]);

  useEffect(() => {
    const heldCodexDraftNeedsRecovery = !sessionConfirmed && hasPendingCodexHistoryTransfer;
    if (status !== "connected" || sessionStarted || contextPending || heldCodexDraftNeedsRecovery) return;

    if (conversationId === "new") {
      if (rebindConversationId) {
        // #11525 - re-bind the same conversation after a credential Reconnect
        // (no duplicate conversation). Truthiness guard, never `!== null`.
        resumeSession(rebindConversationId);
      } else if (resumeByContextPath) {
        startSession({
          leaderId: leaderId ?? undefined,
          context: initialContext,
          resumeByContextPath,
        });
      } else {
        startSession(leaderId ?? undefined, initialContext);
      }
      setSessionStarted(true);
    } else {
      resumeSession(conversationId);
      setSessionStarted(true);
    }
  }, [status, conversationId, leaderId, sessionStarted, startSession, resumeSession, initialContext, resumeByContextPath, contextPending, sessionConfirmed, hasPendingCodexHistoryTransfer, rebindConversationId]);

  // #11525 - the server refused the rebind resume: the hook dropped the id, so
  // re-running the effect above takes the `startSession` branch (one-shot).
  useEffect(() => {
    if (rebindRefused) setSessionStarted(false);
  }, [rebindRefused]);

  useEffect(() => {
    if (resumedFrom && onThreadResumed) {
      onThreadResumed(resumedFrom.conversationId, resumedFrom.timestamp, resumedFrom.messageCount);
    }
  }, [resumedFrom, onThreadResumed]);

  useEffect(() => {
    if (realConversationId && onRealConversationId) {
      onRealConversationId(realConversationId);
    }
    // Deterministic rail-refresh signal for a FRESHLY-started conversation
    // (conversationId === "new"): the server has just created the row and
    // assigned this real id. The Recent Conversations rail is a SEPARATE
    // `useConversations` instance whose realtime own-channel INSERT can miss the
    // create — it lands in the rail's navigation/re-subscribe window, which
    // supabase-js does not replay, and the rail's mount-time backfills already
    // ran before the row existed. So the new conversation surfaces only after a
    // reload (the reported bug; #5391/#5421/#5436 tuned the realtime timing but
    // could not close a race they cannot observe). Emit a window event the rail
    // listens for and refetches once — deterministic, independent of realtime.
    // See knowledge-base learning 2026-06-17 rail-realtime-race.
    if (
      realConversationId &&
      conversationId === "new" &&
      typeof window !== "undefined"
    ) {
      window.dispatchEvent(
        new CustomEvent(CONVERSATION_CREATED_EVENT, {
          // `detail.conversationId` is LOAD-BEARING: the rail listener keys its
          // bounded retry's stop-condition on it (refetch until this id appears,
          // since the row commits lazily after this event). Do not remove it.
          detail: { conversationId: realConversationId },
        }),
      );
    }
  }, [realConversationId, onRealConversationId, conversationId]);

  useEffect(() => {
    // Skip the zero-write while a hydration is genuinely pending — either the
    // history fetch is still in flight, or the server has resolved a prior
    // thread (`resumedFrom`) but its history hasn't arrived yet. Both cases
    // would otherwise clobber the prefetched messageCount that `useKbLayoutState`
    // seeded for the trigger label. A fresh `session_started` (no resume) does
    // NOT need the guard — `messages.length === 0` for a brand-new conversation
    // is the correct count, not stale.
    if (messages.length === 0 && (historyLoading || resumedFrom)) return;
    onMessageCountChange?.(messages.length);
  }, [messages.length, onMessageCountChange, historyLoading, resumedFrom]);

  useEffect(() => {
    if (status === "reconnecting") {
      setSessionStarted(false);
    }
  }, [status]);

  // #3448 PR2 — Esc keyboard shortcut with focus guard.
  //
  // Mounts a `document`-level keydown listener only while a turn is in
  // flight (`streaming`) or already aborting (`stopping`, so a quick second
  // Esc is harmlessly ignored by `abort()`'s own no-op-while-stopping
  // guard rather than racing the Stop button into a stale state).
  //
  // Esc-while-typing guard (plan §"Plan-time additions from SpecFlow"):
  // when the user is mid-sentence in the chat textarea, Esc must NOT
  // abort — the textarea's native Esc handling (clear autocomplete, blur)
  // is the more frequent intent. We treat "focused on a textarea with
  // content" as the suppressing condition; an empty textarea, an unfocused
  // textarea, or focus on any other element falls through to abort.
  //
  // Per AGENTS.md `cq-ref-removal-sweep-cleanup-closures`, the effect's
  // cleanup MUST return removeEventListener — orphaned listeners survive
  // unmount and would re-fire abort on a freshly-mounted bubble's first
  // Esc. The test `task 5.7` is the regression gate for this.
  useEffect(() => {
    if (streamState !== "streaming" && streamState !== "stopping") return;
    const handler = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      const target = document.activeElement;
      // Review fix (security): the original guard only suppressed Esc on
      // a non-empty <textarea>. That left native UA Esc semantics (close
      // autocomplete, clear, blur, dismiss dialog) shadowed for:
      //   - <input type="text"> and friends (KB filename input, search box,
      //     dialog text inputs),
      //   - any [contenteditable] element (rich-text widgets),
      //   - elements inside an open Radix/Headless `[role="dialog"]`
      //     where Esc is the established close gesture.
      // For all three, Esc-mid-stream now defers to the local handler:
      // user closes the dialog / clears the input WITHOUT also burning
      // their billable turn. Stop via the on-screen button still works.
      if (target instanceof HTMLElement) {
        if (target.closest('[role="dialog"]')) return;
        if (target.isContentEditable) return;
        const hasContent =
          (target instanceof HTMLInputElement &&
            target.type !== "checkbox" &&
            target.type !== "radio" &&
            target.value.length > 0) ||
          (target instanceof HTMLTextAreaElement && target.value.length > 0);
        if (hasContent) return;
      }
      e.preventDefault();
      abort();
    };
    document.addEventListener("keydown", handler);
    return () => document.removeEventListener("keydown", handler);
  }, [streamState, abort]);

  // First-run send (Command Center -> /dashboard/chat/new?msg=..&fr=1): upload
  // staged files FIRST, then send ONE message (see lib/first-run-send.ts).
  // `fr=1` is the only signal that the module-global pending-file store belongs
  // to THIS navigation; without it a later "New conversation" click inside the
  // store TTL would upload and send those files into an unrelated chat.
  const frParam = searchParams.get("fr");
  const MAX_FIRST_RUN_RETRIES = 1; // one re-arm under a new session, then the text-only final attempt
  const unmountedRef = useRef(false);
  const firstRun = useRef({ started: false, retries: 0, msg: null as string | null, rearm: false });
  const [firstRunBusy, setFirstRunBusy] = useState(false);
  // A final first-run refusal puts the typed text back in the composer (the
  // `?msg=` param is already stripped); ChatInput applies it once via
  // `restoredDraft` (appended to any draft already there, never overwriting it).
  // Between a NON-final refusal and Reconnect the message exists only in
  // `firstRun.current.msg` (the re-arm), by design; it is restored only here.
  const [restoredDraft, setRestoredDraft] = useState<string | null>(null);
  // Attachments cannot be restored: say so when a final refusal dropped them.
  const [attachmentsDropped, setAttachmentsDropped] = useState(false);
  const liveRef = useRef({ conversationId: realConversationId, connected: status === "connected", sessionConfirmed });
  liveRef.current = { conversationId: realConversationId, connected: status === "connected", sessionConfirmed };
  useEffect(() => {
    unmountedRef.current = false; // StrictMode re-mounts after a simulated unmount
    return () => {
      unmountedRef.current = true;
      liveRef.current = { conversationId: null, connected: false, sessionConfirmed: false }; // unmount = dead
    };
  }, []);
  useEffect(() => {
    const fr = firstRun.current;
    if (fr.started || !sessionConfirmed) return;
    const msg = msgParam ?? fr.msg;
    const filesEligible =
      (frParam === "1" || fr.rearm) && conversationId === "new" && variant === "full" && !resumedFrom;
    const files = filesEligible ? getPendingFiles() : [];
    if (!msg && files.length === 0) return;
    if (files.length > 0 && !realConversationId) return; // wait; the msg-only path must not wait
    fr.started = true;
    if (files.length > 0) clearPendingFiles();
    if (msgParam || frParam) router.replace(pathname, { scroll: false });
    if (files.length > 0) setFirstRunBusy(true); // the msg-only send is synchronous
    void runFirstRunSend({
      msgParam: msg,
      files,
      conversationId: realConversationId,
      getLive: () => liveRef.current,
      upload: uploadPendingFiles,
      send: sendMessage,
      onFinalRefusal: (text, droppedAttachments) => {
        if (unmountedRef.current) return;
        if (text) setRestoredDraft(text);
        if (droppedAttachments > 0) setAttachmentsDropped(true);
      },
      final: fr.retries >= MAX_FIRST_RUN_RETRIES,
    })
      .then(({ retry }) => {
        if (unmountedRef.current) return;
        if (retry && fr.retries < MAX_FIRST_RUN_RETRIES) {
          fr.retries += 1;
          fr.started = false;
          fr.rearm = true;
          fr.msg = msg;
          if (files.length) setPendingFiles(files);
        }
      })
      .finally(() => {
        if (!unmountedRef.current) setFirstRunBusy(false);
      });
    // `firstRunBusy` re-runs this effect after a re-arm: the session may
    // already have re-confirmed while the upload was in flight.
  }, [sessionConfirmed, msgParam, frParam, realConversationId, conversationId, variant, resumedFrom, sendMessage, router, pathname, firstRunBusy]);

  // #9557 — `?q=` prefill strip. `router.replace(pathname)` clears the WHOLE
  // query, so this fires only on the surface that actually consumes the
  // param (full variant, route id "new") AND only while no first-run params
  // are pending — an eager strip would wipe `msg`/`fr` before the first-run
  // effect above reads them, and that effect's own strip already removes
  // `q` when it runs. On every other surface the foreign param is left
  // untouched. Latched like the first-run once-guard so the strip fires
  // exactly once per mount — a second `?q=` navigation to this same pathname
  // leaves its param in the URL (same once-per-mount scope as firstRun).
  // The wholesale clear also drops params outside the deferral set (e.g.
  // `leader` — unlike the first-run strip, this effect has no
  // `sessionConfirmed` gate, so a crafted `?q=&leader=` URL CAN strip leader
  // before startSession consumes it while `status` is still connecting).
  // No producer emits `q` combined with other params; the reachable cases
  // are crafted-URL-only residue.
  const qStrippedRef = useRef(false);
  useEffect(() => {
    if (qStrippedRef.current) return;
    if (
      qParam === null ||
      variant !== "full" ||
      conversationId !== "new" ||
      msgParam ||
      frParam
    ) {
      return;
    }
    qStrippedRef.current = true;
    router.replace(pathname, { scroll: false });
  }, [qParam, variant, conversationId, msgParam, frParam, router, pathname]);

  useEffect(() => {
    if (!sessionStarted || sessionConfirmed) return;

    const timer = setTimeout(() => {
      setSessionStartTimeout(true);
    }, 10_000);

    return () => clearTimeout(timer);
  }, [sessionStarted, sessionConfirmed]);

  const respondingLeaders = messages
    .filter((m) => m.role === "assistant" && m.leaderId)
    .reduce<DomainLeaderId[]>((acc, m) => {
      if (m.leaderId && !acc.includes(m.leaderId)) acc.push(m.leaderId);
      return acc;
    }, []);

  const hasUserMessage = messages.some((m) => m.role === "user");
  const hasAssistantMessage = messages.some((m) => m.role === "assistant");

  // feat-one-shot-concierge-web-duplicate-question-box — the agent is PARKED
  // (awaiting the operator, NOT working) while an unresolved `review_gate` or
  // `autonomous_disclosure` is on screen. These are the exact two surfaces
  // whose `canUseTool` site (permission-callback.ts) sets the server
  // conversation status to `waiting_for_user`, which cc-dispatcher.ts then
  // observes to pause the runaway wall-clock (cc-dispatcher.ts:2530).
  // Both keep `streamState === "streaming"` (they are not turn-active events),
  // so the live-narration slot below would otherwise show a contradictory
  // "Still working…" spinner while the operator is being asked to decide. The
  // amber prompt card already conveys the waiting state, so suppressing the
  // spinner is sufficient.
  //
  // Deliberately NOT `interactive_prompt`: after the AskUserQuestion de-dup,
  // the still-emitted interactive_prompt kinds (diff / todo_write /
  // notebook_edit / plan_preview) are AUTO-ALLOWED in `canUseTool` — the agent
  // keeps streaming while they render as informational "ack" cards. Gating on
  // them would dark real narration for the rest of a genuinely-working turn.
  //
  // Turn-scoped (`i > lastUserIdx`): an unresolved gate is durable in
  // `messages` (nothing prunes it — `stream_end` prunes only `tool_use_chip`),
  // so a gate abandoned by a prior turn (timeout / abort / the operator
  // ignored it and sent a new message) would otherwise dark the narration on
  // every later streaming turn. Only a gate AFTER the last user message counts.
  const lastUserIdx = messages.map((m) => m.role).lastIndexOf("user");
  const awaitingUserInput = messages.some(
    (m, i) =>
      i > lastUserIdx &&
      (((m.type === "review_gate" || m.type === "autonomous_disclosure") &&
        !m.resolved) ||
        // #4672 — a durable approval card the agent is still waiting on also dark-launches the spinner. Once the agent
        // stopped waiting (timeout deny) it is working again, so only a LIVE wait counts.
        (m.type === "approval_request" &&
          m.status === "pending" &&
          m.agentWaiting)),
  );

  // #9515 — the consolidated working box: liveNarration renders INSIDE the
  // sole active leader's newest transitional text bubble (the same tip the
  // reducer's foldNarrationIntoTrail targets). When no bubble exists yet —
  // narration can arrive before the first stream/tool_use — a thin
  // standalone live line renders below the list (one working surface at a
  // time, never two).
  const narrationTargetId = (() => {
    if (!liveNarration || activeLeaderIds.length !== 1) return undefined;
    const leader = activeLeaderIds[0];
    for (let i = messages.length - 1; i >= 0; i--) {
      const m = messages[i];
      if (
        m.type === "text" &&
        m.leaderId === leader &&
        (m.state === "thinking" ||
          m.state === "tool_use" ||
          m.state === "streaming")
      ) {
        return m.id;
      }
    }
    return undefined;
  })();

  // Deterministic rail-refresh signal for the VIEWED conversation's status
  // (PR #9270 — same class as CONVERSATION_CREATED_EVENT above: the rail's
  // realtime UPDATE can miss or die unobserved mid-view, so its badge stayed
  // at the previous terminal value for the whole run). Dispatch on DERIVED
  // turn boundaries — `streamState` transitions and the `awaitingUserInput`
  // gate transition — never on wire frames: the cc path emits no
  // `stream_start`, and `session_started` fires on socket bind/resume (a
  // resume-on-view would falsely signal activity — the plan's inverse-lie
  // AC). The rail listener debounces bursts and refetches quietly; the status
  // value stays server-owned.
  //
  // Ref seeded with the mount-time signal (the codebase's "seed with CURRENT
  // value" idiom — mount is not a transition, so it must never emit: a
  // resume-on-view is not activity). The tuple compare suppresses firing on
  // realConversationId/conversationId-only changes (mid-stream id resolution).
  // `detail.conversationId` is carried for parity with
  // CONVERSATION_CREATED_EVENT and future scoped consumers — the current rail
  // listener intentionally ignores it (the refetch is the whole scoped list).
  const activitySignalRef = useRef({
    streamState,
    awaiting: awaitingUserInput,
  });
  useEffect(() => {
    const convId = realConversationId ?? conversationId;
    const sig = { streamState, awaiting: awaitingUserInput };
    const prev = activitySignalRef.current;
    activitySignalRef.current = sig;
    if (prev.streamState === sig.streamState && prev.awaiting === sig.awaiting) {
      return;
    }
    if (typeof window === "undefined" || !convId || convId === "new") return;
    window.dispatchEvent(
      new CustomEvent(CONVERSATION_ACTIVITY_EVENT, {
        detail: { conversationId: convId },
      }),
    );
  }, [streamState, awaitingUserInput, realConversationId, conversationId]);

  // feat-debug-mode-stream — the separate debug drawer. Visibility is the
  // `debug-mode` flag (all roles during beta); the panel filters debug_event frames out of
  // the main message flow (they render null inline). `connected` drives the
  // disconnected affordance; `hadCompletedTurn` sharpens the empty-vs-
  // unavailable hint. Emission is server-gated independently — this only
  // renders frames that already arrived over the ephemeral WS.
  // Non-throwing: a provider-less render surface (older test harnesses, any
  // future provider-less mount) reads "no flag info" as OFF — fail-closed, the
  // panel hides. Mirrors how other provider-optional chat components degrade.
  const debugAvailable = useOptionalFeatureFlag("debug-mode");
  const debugEvents = useMemo(
    () =>
      messages.filter(
        (m): m is ChatDebugEventMessage => m.type === "debug_event",
      ),
    [messages],
  );
  // Review F10: gate the legacy `isClassifying` chip on the lifecycle bar
  // being idle — once the bar takes over routing/active/ended, the legacy
  // chip must not double-render with the bar.
  // Defense-in-depth: never render the routing chip while the history fetch
  // is in flight (`historyLoading`) or after a confirmed resume of a prior
  // thread (`resumedFrom`). Either signal proves the user-only message
  // snapshot does not represent an unanswered question — the assistant row is
  // still in transit, or it was never persisted (legacy cc-path conversations
  // pre-#3286). Without this gate, "Continue thread" would re-render the chip
  // on every resumed thread that already has an answer.
  const isClassifying =
    hasUserMessage &&
    !hasAssistantMessage &&
    routeSource === null &&
    workflow.state === "idle" &&
    !historyLoading &&
    resumedFrom === null;

  // Review F3: workflow has ended either in-memory (this session) or in the
  // persisted DB column (reload of an already-ended conversation).
  const workflowEnded = workflow.state === "ended" || workflowEndedAt !== null;

  // #5394 Layer B — drive the composer's repo-setup state from the active
  // workspace's repo_status (workspaces-backed, same source as the Layer A
  // gate). While `cloning` the hook polls every 2s so this auto-transitions to
  // ready (prop → null, composer re-enables) WITHOUT a manual refresh; `error`
  // surfaces the reconnect CTA. Any other status (ready / not_connected) → null.
  const { data: activeRepo } = useActiveRepo();
  const repoSetupState: "cloning" | "error" | null =
    activeRepo?.repoStatus === "cloning"
      ? "cloning"
      : activeRepo?.repoStatus === "error"
        ? "error"
        : null;

  // Returns `false` when the message was NOT accepted so the composer keeps the
  // draft. Refuses BEFORE `onBeforeSend` so analytics never counts a refused send.
  function handleSend(message: string, attachments?: AttachmentRef[]): boolean {
    if (status !== "connected" || credentialBlocked) return false;
    onBeforeSend?.(message);
    const sent =
      attachments && attachments.length > 0
        ? sendMessage(message, attachments)
        : sendMessage(message);
    if (sent !== false) setAttachmentsDropped(false);
    return sent;
  }

  const isFull = variant === "full";
  // h-full (NOT h-[100dvh] / calc): the <main> slot is already a bounded flex
  // item, so h-full fills it exactly. h-[100dvh] overflowed the slot by the top
  // bar's height and pushed the composer below the fold; a calc(100dvh-bar)
  // regresses on notched devices because this PR's viewportFit:cover makes the
  // bar's safe-top inset non-zero. `relative` anchors the Jump-to-latest pill.
  const rootClass = isFull
    ? "relative flex h-full flex-col md:h-full"
    : "relative flex h-full min-w-0 flex-col";
  const widthWrapper = isFull ? "mx-auto max-w-3xl" : "max-w-none";
  const inputPadX = isFull ? "px-4 md:px-6" : "px-4";

  return (
    <div className={rootClass}>
      {isFull && (
        <header className="flex shrink-0 items-center justify-between border-b border-soleur-border-default px-4 py-3 md:px-6">
          <div className="flex min-w-0 items-center gap-3">
            <NavLink
              href="/dashboard"
              aria-label="Back to dashboard"
              className="flex shrink-0 items-center text-soleur-text-secondary hover:text-soleur-text-primary md:hidden"
            >
              <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                <polyline points="15 18 9 12 15 6" />
              </svg>
            </NavLink>

            {activeLeaderIds.length > 0 && (
              <span className="min-w-0 truncate text-sm text-soleur-text-secondary md:hidden">
                {activeLeaderIds.map((id) => getDisplayName(id)).join(", ")} responding
              </span>
            )}

            <span className="hidden text-sm font-semibold text-soleur-text-primary md:inline">
              Dashboard
            </span>
          </div>
          <div className="flex shrink-0 items-center gap-3">
            <AutoRunChip autonomous={autonomousPosture} />
            <StatusIndicator status={status} disconnectReason={disconnectReason} />
          </div>
        </header>
      )}

      {routeSource && respondingLeaders.some((id) => id !== CC_ROUTER_LEADER_ID) && (
        <RoutedLeadersStrip
          routeSource={routeSource}
          routedLeaders={respondingLeaders}
          getDisplayName={getDisplayName}
          isFull={isFull}
        />
      )}

      {/* #5282 State 1 — REWIRED through `deriveReconnectView` (was a bare
          `status === "reconnecting"` check). The selector gives connection
          state precedence over the State-2 watchdog chip (AC12), and the
          latest-wins reducer slice guarantees exactly ONE banner across a flap
          (AC4). aria-live polite so SRs announce the transient state. */}
      {reconnectView.kind === "connection_lost" && (
        <div
          data-testid="connection-banner"
          aria-live="polite"
          className={`border-b border-yellow-800/50 bg-yellow-950/20 px-4 py-2 ${isFull ? "md:px-6" : ""}`}
        >
          <div className="flex items-center justify-between">
            <span className="text-xs text-yellow-300">Connection lost. Reconnecting…</span>
            <Button
              variant="ghost"
              onClick={reconnect}
              className="text-xs text-yellow-400 underline hover:text-yellow-300"
            >
              Retry now
            </Button>
          </div>
        </div>
      )}

      {/* #5282 State 3 — unrecoverable (in-flight session reclaimed after grace,
          or non-transient close). Sticky: a late reattach frame cannot flip
          this to State 4 (sticky guard in the reducer + this branch taking
          precedence over the State-4 notice below). The honest "your session is
          gone; resume with context" affordance, never a stale-resume lie. */}
      {connection.phase === "unrecoverable" && (
        <div
          data-testid="connection-unrecoverable"
          aria-live="polite"
          className={`border-b border-red-900/50 bg-red-950/20 px-4 py-2 ${isFull ? "md:px-6" : ""}`}
        >
          <div className="flex items-center justify-between gap-3">
            <span className="text-xs text-red-300">
              Your place is held — your full conversation is intact. Start a new message to resume with full context.
            </span>
            <Button
              variant="ghost"
              onClick={() => {
                if (hasPendingCodexHistoryTransfer) setSessionStarted(true);
                resumeAfterUnrecoverable();
              }}
              className="shrink-0 text-xs text-red-200 underline hover:text-red-100"
            >
              Resume with full context
            </Button>
          </div>
        </div>
      )}

      {/* #5282 State 4 — DERIVED transient "successful resume" notice (not a
          reducer phase). Shown only when a reconnect-reattach set `resumedAt`
          AND we are not in the sticky `unrecoverable` state (which takes
          precedence above — enforces "no 3→4 flip" at the render layer). */}
      {showResumedNotice && (
        <div
          data-testid="connection-resumed"
          aria-live="polite"
          className={`border-b border-emerald-900/50 bg-emerald-950/20 px-4 py-2 ${isFull ? "md:px-6" : ""}`}
        >
          <span className="text-xs text-emerald-300">
            {/* #13891 CPO C9 — never say "workspace restored" next to a card saying the latest version was not
                loaded: while `stale_workspace` shows, the strip says only "Continuing…". */}
            {storageNotice?.variant === "stale_workspace"
              ? RECONNECT_STRIP_STALE_WORKSPACE_COPY
              : connection.resumedAt
                ? `— Continuing from ${new Date(connection.resumedAt).toLocaleString()} · workspace restored —`
                : "— Continuing… · workspace restored —"}
          </span>
        </div>
      )}

      {/* Review F15: WorkflowLifecycleBar is sticky context above the
          scroll region — moving it OUTSIDE the `overflow-y-auto` container
          keeps it pinned regardless of message-list scroll position.

          #3774: thread the accumulated cost from `usageData` (driven by the
          legacy `usage_update` setState at `ws-client.ts:791-806`) into the
          active lifecycle slice so the bar can render the running total.
          The reducer's `cumulativeCostUsd` field exists on the type but is
          never written by any arm — this prop-time merge is the minimum
          fix to expose the existing data without introducing a second
          source of truth. */}
      <WorkflowLifecycleBar
        lifecycle={
          workflow.state === "active" && usageData
            ? {
                ...workflow,
                cumulativeCostUsd: usageData.totalCostUsd,
                costProvenance: usageData.costProvenance,
              }
            : workflow
        }
        onStartNewConversation={() => router.push("/dashboard")}
      />

      <div
        ref={messagesScrollRef}
        onScroll={recomputeNearBottom}
        className={`min-w-0 flex-1 overflow-y-auto px-4 py-4 ${isFull ? "md:px-6" : ""}`}
      >
        {lastError && activeErrorKey !== dismissedErrorKey && (
          // `data-rate-limit-exceeded` is a load-bearing canary attribute —
          // see e2e/cc-soleur-go-security.e2e.ts FR3.4 (Stage 6 PR-C #2939).
          // Pattern mirrors `data-error-boundary` at error-boundary-view.tsx.
          <div
            className={`mb-4 ${widthWrapper}`}
            data-rate-limit-exceeded={lastError.code === "rate_limited" ? "" : undefined}
          >
            {isDelegationError(lastError.code) ? (
              <DelegationErrorCard errorCode={lastError.code} message={lastError.message} />
            ) : isOpencodeRefusalErrorCode(lastError.code) ? (
              <OpencodeRefusalBanner
                errorCode={lastError.code}
                message={lastError.message}
                onDismiss={() => setDismissedErrorKey(activeErrorKey)}
              />
            ) : (
              <ErrorCard
                confirmLabel="Acknowledge provider change"
                onConfirm={lastError.code === "codex_history_transfer_required"
                  && lastError.conversationId
                  && lastError.authModeGeneration !== undefined
                  && lastError.noticeNonce
                  ? () => acknowledgeCodexHistoryTransfer(lastError.conversationId!, lastError.authModeGeneration!, lastError.noticeNonce!)
                  : undefined}
                title={lastError.code === "codex_history_transfer_required" ? "Codex account changed" : cardCopy.title}
                message={lastError.message}
                onRetry={
                  credentialBlocked
                    ? onSessionReconnect
                    : lastError.code !== "subscription_limit" && lastError.code !== "codex_history_transfer_required" && lastError.code !== "codex_dispatch_unavailable" && lastError.code !== "codex_resend_unavailable" &&
                        // #11599 — Reconnect does not resend and the socket stays up: no retry on either card.
                        !isAuthModeErrorCode(lastError.code)
                      ? reconnect
                      : undefined
                }
                retryLabel="Reconnect"
                action={
                  lastError.action && cardCopy.actionLabel
                    ? { ...lastError.action, label: cardCopy.actionLabel }
                    : lastError.action
                }
                // Settings opens in a new tab for the credential cards so this
                // chat (draft, transcript, helper line) survives the trip.
                newTab={credentialBlocked}
                onDismiss={() => setDismissedErrorKey(activeErrorKey)}
              />
            )}
          </div>
        )}

        {sessionStartTimeout && !sessionConfirmed && !sessionTimeoutDismissed && !credentialBlocked && (
          <div className={`mb-4 ${widthWrapper}`}>
            <ErrorCard
              title="Session Failed to Start"
              message="The server did not confirm the session within 10 seconds. Please try again."
              onRetry={onSessionReconnect}
              retryLabel="Reconnect"
              onDismiss={() => setSessionTimeoutDismissed(true)}
            />
          </div>
        )}

        {messages.length === 0 && !isClassifying && !lastError && !historyLoading && (
          <div className="flex h-full items-center justify-center">
            <p className="text-sm text-soleur-text-secondary">
              Send a message to get started
            </p>
          </div>
        )}

        <div className={`min-w-0 space-y-4 ${widthWrapper}`}>
          {(() => {
            const seenSoFar = new Set<string>();
            const rendered = messages.map((msg, idx) => {
              const isFirst = msg.leaderId && !seenSoFar.has(msg.leaderId);
              if (msg.leaderId) seenSoFar.add(msg.leaderId);

              // Render dispatch with `: never` exhaustiveness rail per
              // `cq-union-widening-grep-three-patterns`. A new ChatMessage
              // variant without a case here fails `tsc --noEmit`.
              let body: React.ReactNode;
              switch (msg.type) {
                case "text":
                  body = (
                    <MessageBubble
                      role={msg.role}
                      content={msg.content}
                      leaderId={msg.leaderId}
                      showFullTitle={!!isFirst}
                      messageState={msg.state}
                      toolLabel={msg.toolLabel}
                      activity={msg.activity}
                      currentActivityStartedAt={msg.currentActivityStartedAt}
                      interrupted={msg.interrupted}
                      liveNarration={
                        msg.id === narrationTargetId ? liveNarration : undefined
                      }
                      liveNarrationStartedAt={
                        msg.id === narrationTargetId
                          ? liveNarrationStartedAt
                          : undefined
                      }
                      suppressLive={awaitingUserInput}
                      // #5282 AC12 — suppress the State-2 watchdog chip whenever
                      // State 1 (connection-lost banner) is showing, so the two
                      // can never render simultaneously.
                      retrying={msg.retrying && reconnectView.kind !== "connection_lost"}
                      getDisplayName={getDisplayName}
                      getIconPath={getIconPath}
                      attachments={msg.attachments}
                      delivery={msg.delivery}
                      recoveryExpired={msg.recoveryExpired}
                      onResend={msg.delivery === "retryable" ? () => resendMessage(msg) : undefined}
                      resendDisabled
                      variant={variant}
                      status={msg.status}
                      usage={msg.usage}
                      unanswered={msg.unanswered}
                    />
                  );
                  break;
                case "review_gate":
                  body = (
                    <ReviewGateCard
                      gateId={msg.gateId}
                      question={msg.question}
                      options={msg.options}
                      header={msg.header}
                      descriptions={msg.descriptions}
                      stepProgress={msg.stepProgress}
                      resolved={msg.resolved}
                      selectedOption={msg.selectedOption}
                      gateError={msg.gateError}
                      refusal={refusal}
                      resetKey={refusalEpoch}
                      onSelect={handleReviewGateResponse}
                    />
                  );
                  break;
                case "autonomous_disclosure":
                  body = (
                    <AutonomousDisclosureBanner
                      gateId={msg.gateId}
                      existingWorkspace={msg.existingWorkspace}
                      resolved={msg.resolved}
                      refusal={refusal}
                      resetKey={refusalEpoch}
                      onRespond={handleAutonomousDisclosureResponse}
                    />
                  );
                  break;
                case "subagent_group":
                  body = (
                    <SubagentGroup
                      parentSpawnId={msg.parentSpawnId}
                      parentLeaderId={msg.parentLeaderId}
                      parentTask={msg.parentTask}
                      subagents={msg.children}
                      getDisplayName={getDisplayName}
                      getIconPath={getIconPath}
                      variant={variant}
                    />
                  );
                  break;
                case "interactive_prompt": {
                  body = renderInteractivePromptCard(msg, (response) =>
                    handleInteractivePromptResponse(
                      msg.promptId,
                      msg.conversationId,
                      response,
                    ),
                    refusal,
                    refusalEpoch,
                  );
                  break;
                }
                case "workflow_ended":
                  body = (
                    <div
                      data-message-type="workflow_ended"
                      className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/40 px-4 py-3"
                    >
                      <p className="text-sm text-soleur-text-primary">
                        Workflow{" "}
                        <span className="font-semibold">{msg.workflow}</span>{" "}
                        ended:{" "}
                        {/* Status renders through lib/workflow-ended-copy.ts ›
                            workflowEndedCopy — the raw enum token never reaches
                            the transcript. Styling still keys on the raw
                            status (completed=emerald, rest=red). */}
                        <span
                          className={
                            msg.status === "completed"
                              ? "text-emerald-400"
                              : "text-red-400"
                          }
                        >
                          {workflowEndedCopy(msg.status).copy}
                        </span>
                      </p>
                      {msg.summary ? (
                        <p className="mt-1 text-xs text-soleur-text-secondary">{msg.summary}</p>
                      ) : null}
                    </div>
                  );
                  break;
                case "tool_use_chip":
                  // F13: `msg.leaderId` is already narrowed to "cc_router" | "system"
                  // by the ChatToolUseChipMessage type — no cast needed.
                  body = (
                    <ToolUseChip
                      toolName={msg.toolName}
                      toolLabel={msg.toolLabel}
                      leaderId={msg.leaderId}
                    />
                  );
                  break;
                case "context_reset":
                  // #3269 — inline lifecycle notice mirroring `workflow_ended`
                  // shape. Copy is read from `CONTEXT_RESET_COPY[msg.reason]`
                  // (single source of truth shared with the RTL test).
                  body = (
                    <div
                      data-message-type="context_reset"
                      className="rounded-xl border border-soleur-border-default bg-soleur-bg-surface-1/40 px-4 py-3"
                    >
                      <p className="text-sm text-soleur-text-primary">
                        {CONTEXT_RESET_COPY[msg.reason]}
                      </p>
                    </div>
                  );
                  break;
                case "approval_request":
                  // #4672 — durable, action-bound approval card. The view is server-built from the hashed canonical
                  // action; this surface renders it and sends the Owner's decision, nothing else.
                  body = (
                    <ApprovalRequestCard
                      approvalId={msg.approvalId}
                      view={msg.view}
                      status={msg.status}
                      expiresAt={msg.expiresAt}
                      requestCount={msg.requestCount}
                      viewerRole={msg.viewerRole}
                      requester={msg.requester}
                      agentWaiting={msg.agentWaiting}
                      agentWaitUnknown={msg.agentWaitUnknown}
                      decideOutcome={msg.decideOutcome}
                      approvalUnusable={msg.approvalUnusable}
                      newerRequestExists={hasNewerPendingRequest(messages, idx)}
                      expiredAfterApproval={msg.expiredAfterApproval}
                      decidedByViewer={msg.decideOutcome === "decided" || msg.decideOutcome === "unchanged"}
                      decidedLabel={
                        msg.decideOutcome === "decided" || msg.decideOutcome === "unchanged"
                          ? "by you"
                          : undefined
                      }
                      actionSha256={msg.actionSha256}
                      mergeResult={msg.mergeResult}
                      onDecide={(decision, shown) =>
                        handleApprovalDecide({
                          approvalId: msg.approvalId,
                          conversationId: msg.conversationId,
                          decision,
                          // Only a vend or merge Approve carries the hash that was on screen.
                          ...(shown !== undefined ? { shownActionSha256: shown } : {}),
                        })
                      }
                    />
                  );
                  break;
                case "debug_event":
                  // feat-debug-mode-stream — harness instruction-stream events
                  // render in the SEPARATE collapsed <DebugStreamPanel> below,
                  // NOT inline in the conversation. The case exists to satisfy
                  // the `: never` exhaustiveness rail; inline body is null.
                  body = null;
                  break;
                case "turn_summary":
                  // feat-reasoning-chat-boxes (#5370) — durable per-turn summary
                  // box, rendered INLINE in the main conversation (plain-text;
                  // never MarkdownRenderer — see TurnSummaryBubble security note).
                  body = <TurnSummaryBubble content={msg.content} />;
                  break;
                case "task_completed":
                  // feat-session-completion-inline — the inline completion
                  // card (sanitized plain-text title; mounting it fires the
                  // inbox read-mark, so "read" implies the card painted).
                  body = (
                    <TaskCompletedCard
                      title={msg.content}
                      inboxItemId={msg.inboxItemId}
                    />
                  );
                  break;
                default: {
                  const _exhaustive: never = msg;
                  void _exhaustive;
                  body = null;
                }
              }

              return (
                <div key={msg.id} className="min-w-0">
                  {body}
                </div>
              );
            });
            // #13891 (CTO V7) — one storage card slot, not a message: it sits after the last settled message and
            // above any in-flight reply (brief section 5), so a streaming bubble never ends up above it. Its live
            // region is ALWAYS mounted (empty and visually hidden at the end of the list when there is no card): a
            // `role="status"` region inserted already populated is not reliably announced, so the same keyed node
            // receives the card when it arrives.
            rendered.splice(
              storageNotice ? resolveStorageNoticeIndex(storageNotice, messages) + 1 : rendered.length,
              0,
              <div
                key="workspace-storage-notice"
                role="status"
                aria-live="polite"
                data-testid="workspace-storage-notice-region"
                className={storageNotice ? "min-w-0" : "sr-only"}
              >
                {storageNotice && <WorkspaceStorageNoticeCard variant={storageNotice.variant} />}
              </div>,
            );
            return rendered;
          })()}

          {isClassifying && (
            // Reuses MessageBubble's tool_use treatment (active border + Working
            // badge + ToolStatusChip) so the routing chip matches every
            // subsequent in-flight assistant turn rather than rendering a
            // distinct flat row. Outer wrapper preserves the routing-chip
            // testid for existing presence/absence assertions.
            // #9515 — the routing chip IS the working box while it shows:
            // narration folds INTO it (no separate line below).
            <div className="flex justify-start" data-testid="routing-chip">
              <MessageBubble
                role="assistant"
                content=""
                leaderId={CC_ROUTER_LEADER_ID}
                messageState="tool_use"
                toolLabel="Routing to the right experts..."
                liveNarration={!narrationTargetId ? liveNarration : undefined}
                liveNarrationStartedAt={
                  !narrationTargetId ? liveNarrationStartedAt : undefined
                }
                suppressLive={awaitingUserInput}
                getDisplayName={getDisplayName}
                getIconPath={getIconPath}
                variant={variant}
              />
            </div>
          )}

          {/* #9515 — consolidated working box: the live narration renders
              INSIDE the active bubble via ActivityTrail (narrationTargetId).
              This fallback line exists ONLY for the pre-bubble window — a
              narration can arrive before the first stream/tool_use creates
              the box it will fold into. Once a bubble exists the narration
              lives inside it and this line disappears — one working surface,
              never two. Gated on `!awaitingUserInput` for the same parked-
              gate suppression as the in-box live line. */}
          {streamState === "streaming" &&
            liveNarration &&
            !narrationTargetId &&
            !isClassifying &&
            !awaitingUserInput && (
              <ActivityTrail
                activity={undefined}
                current={{
                  label: liveNarration,
                  startedAt: liveNarrationStartedAt,
                }}
              />
            )}

          <NotificationPrompt visible={showNotificationPrompt} />
          {/* PR-B (#3603) — per-thread transparency marker for the
              row-absence cohort. Component self-gates on the cohort window,
              sunset date, message shape, and streaming state; rendering an
              empty pass when any gate fails. Mounted before
              `messagesEndRef` so scroll-into-view still lands on the
              composer anchor, not the marker. */}
          <CohortMissingReplyMarker
            createdAt={conversationCreatedAt}
            messages={messages}
            isTurnInFlight={streamState !== "idle"}
          />
          <DebugStreamPanel
            available={debugAvailable}
            events={debugEvents}
            connected={status === "connected"}
            hadCompletedTurn={hasAssistantMessage && streamState === "idle"}
          />
          <div ref={messagesEndRef} />
        </div>
      </div>

      {isFull &&
        (activeLeaderIds.length > 0 ||
          (usageData &&
            (usageData.costProvenance === "unavailable" ||
              usageData.totalCostUsd > 0))) && (
        <div className="hidden border-t border-soleur-border-default/50 px-4 py-1.5 md:block md:px-6">
          <p className="text-xs text-soleur-text-muted">
            {activeLeaderIds.length > 0 && (
              <>{activeLeaderIds.length} leaders responding</>
            )}
            {usageData &&
              (usageData.costProvenance === "unavailable" ? (
                <span
                  className="font-medium text-amber-800 dark:text-amber-400"
                  title="Spend unknown — not $0. Check your provider console for billed usage."
                >
                  {activeLeaderIds.length > 0 && " · "}
                  Spend unavailable (not $0)
                </span>
              ) : usageData.totalCostUsd > 0 ? (
                <span
                  className="text-soleur-text-secondary"
                  title="Estimated settled spend for completed turns; excludes in-flight turns and late provider adjustments."
                >
                  {activeLeaderIds.length > 0 && " · "}
                  ~${usageData.totalCostUsd.toFixed(4)}
                  <span className="text-soleur-text-muted ml-1">est. (settled turns)</span>
                </span>
              ) : null)}
          </p>
        </div>
      )}

      {/* Composer + Jump-to-latest share a `relative` shell so the pill anchors
          to the composer's actual top edge (bottom-full), never overlapping a
          grown multi-line composer, and rides up with the keyboard via the
          composer's own marginBottom. The pill is NOT inside the messages scroll
          div (it would scroll away exactly when the user is scrolled up). */}
      <div className="relative shrink-0">
        {showJumpButton && (
          <Button
            variant="outlined"
            type="button"
            onClick={handleJumpToLatest}
            aria-label="Jump to latest"
            className="absolute bottom-full left-1/2 z-10 mb-2 flex min-h-11 -translate-x-1/2 items-center gap-1.5 rounded-full border border-soleur-border-default bg-soleur-bg-surface-2 px-4 text-sm text-soleur-text-primary shadow-lg hover:bg-soleur-bg-surface-3"
          >
            Jump to latest
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
              <polyline points="6 9 12 15 18 9" />
            </svg>
          </Button>
        )}

      <div
        data-tour-id={isFull ? "action:conversation-composer" : undefined}
        style={keyboardInset > 0 ? { marginBottom: keyboardInset } : undefined}
        className={`shrink-0 border-t border-soleur-border-default bg-soleur-bg-base py-3 ${inputPadX} ${isFull ? "safe-bottom md:px-6" : ""}`}
      >
        <div className={`relative min-w-0 ${widthWrapper}`}>
          <AtMentionDropdown
            query={atQuery}
            visible={atVisible}
            customNames={customNames}
            loading={teamNamesLoading}
            onSelect={(id) => {
              setAtVisible(false);
              if (insertRef.current) {
                insertRef.current(`@${getDisplayName(id)}`, atPosition);
              }
            }}
            onDismiss={() => setAtVisible(false)}
          />
          <ChatInput
            onSend={handleSend}
            // The route id "new" is not a real conversation: presign would 404.
            // Until the session is confirmed there is no id to attach under, so
            // pass null (attachments unavailable). `sessionConfirmed` matters:
            // a reconnect leaves realConversationId on the dead pending id.
            conversationId={
              conversationId === "new"
                ? (sessionConfirmed ? realConversationId : null)
                : (realConversationId ?? conversationId)
            }
            onAtTrigger={(query, pos) => {
              setAtQuery(query);
              setAtPosition(pos);
              setAtVisible(true);
            }}
            onAtDismiss={() => setAtVisible(false)}
            atMentionVisible={atVisible}
            disabled={status !== "connected" || firstRunBusy || credentialBlocked}
            workflowEnded={workflowEnded}
            placeholder={
              credentialBlocked
                ? `Update your ${credentialNoun} in Settings, then reconnect`
                : status === "connected"
                  ? (placeholder ??
                      "Follow up or ask another question... Type @ to switch leader")
                  : "Reconnecting..."
            }
            insertRef={insertRef}
            quoteRef={quoteRef}
            focusRef={focusRef}
            draftKey={draftKey}
            // #9557 — `?q=` composer prefill: only the producer's target
            // surface (full-variant /chat/new) consumes it, and `?msg=` wins
            // (auto-send beats prefill). `fr=1` also wins — a staged-files
            // first-run send must not land with a prefill parked beside it.
            // `""` collapses to undefined so a bare `?q=` is a no-op
            // downstream, not a latch burn.
            prefill={
              variant === "full" &&
              conversationId === "new" &&
              !msgParam &&
              !frParam
                ? qParam || undefined
                : undefined
            }
            restoredDraft={restoredDraft ?? undefined}
            streamState={streamState}
            onStop={abort}
            repoSetupState={repoSetupState}
          />
          {/* Always mounted so the live region is announced when its content
              appears (a region inserted together with its text is often missed). */}
          <div role="status" aria-live="polite" data-testid="first-run-restore-status">
            {attachmentsDropped && (
              <p className="mt-2 px-1 text-xs text-soleur-text-secondary">
                Your attachments weren&apos;t sent - attach them again.
              </p>
            )}
          </div>
          <div role="status" aria-live="polite" data-testid="credential-helper-status">
            {credentialBlocked && (
              // Always-visible recovery path (survives a dismissed card): the
              // wording covers "I already saved it in Settings"; Reconnect
              // re-binds the session. No visibilitychange/focus hint exists.
              <div className="mt-2 flex flex-wrap items-center gap-x-2 gap-y-1 px-1 text-xs text-soleur-text-secondary">
                <span>
                  {`Saved your ${credentialNoun} in Settings? Select Reconnect to continue.`}
                </span>
                <Button
                  variant="ghost"
                  type="button"
                  data-testid="credential-helper-reconnect"
                  onClick={onSessionReconnect}
                  className="px-2 py-1 text-xs"
                >
                  Reconnect
                </Button>
              </div>
            )}
          </div>
        </div>
        {!isFull &&
          usageData &&
          (usageData.costProvenance === "unavailable" ? (
            <div
              className="mt-1 px-1 text-xs font-medium text-amber-800 dark:text-amber-400"
              title="Spend unknown — not $0. Check your provider console for billed usage."
            >
              Spend unavailable (not $0)
            </div>
          ) : usageData.totalCostUsd > 0 ? (
            <div
              className="mt-1 px-1 text-xs text-soleur-text-muted"
              title="Estimated settled spend for completed turns; excludes in-flight turns and late provider adjustments."
            >
              ~${usageData.totalCostUsd.toFixed(4)} est.
            </div>
          ) : null)}
        {isFull && (
          <div className="mx-auto mt-1 flex max-w-3xl items-center justify-between text-xs text-soleur-text-secondary">
            <span className="md:hidden">
              {activeLeaderIds.length > 0 && (
                <>{activeLeaderIds.length} leaders responding</>
              )}
              {usageData &&
                (usageData.costProvenance === "unavailable" ? (
                  <span
                    className="font-medium text-amber-800 dark:text-amber-400"
                    title="Spend unknown — not $0. Check your provider console for billed usage."
                  >
                    {activeLeaderIds.length > 0 && " · "}
                    Spend unavailable (not $0)
                  </span>
                ) : usageData.totalCostUsd > 0 ? (
                  <span
                    className="text-soleur-text-secondary"
                    title="Estimated settled spend for completed turns; excludes in-flight turns and late provider adjustments."
                  >
                    {activeLeaderIds.length > 0 && " · "}
                    ~${usageData.totalCostUsd.toFixed(4)} est.
                  </span>
                ) : null)}
            </span>
          </div>
        )}
      </div>
      </div>
    </div>
  );
}
