/**
 * #4672 — the reducer arms for durable approval cards. Upsert by approval id (reattach re-sends are idempotent), a new
 * card settles mid-turn bubbles like a review gate, a status frame folds into the card, and a stale re-send never walks a
 * terminal status back. Also pins the wire card view to the server's `ApprovalView` in both directions.
 */
import { describe, expect, test } from "vitest";
import { applyStreamEvent, type ChatMessage } from "../lib/chat-state-machine";
import type { ApprovalCardView, ApprovalDecideOutcomeWire, WSMessage } from "../lib/types";
import { canonicalizeVendAction } from "../server/approval/canonical";
import { renderApprovalView, type ApprovalView } from "../server/approval/render";
import type { DomainLeaderId } from "../server/domain-leaders";
import { restVend } from "./helpers/vend-rest-fixture";

const APPROVAL_ID = "00000000-0000-4000-8000-000000000006";
const CONV = "00000000-0000-4000-8000-000000000003";

// Type pin: the structural wire view and the server view are assignable both ways, so neither can drift.
const _serverToWire = (v: ApprovalView): ApprovalCardView => v;
const _wireToServer = (v: ApprovalCardView): Omit<ApprovalView, "tool"> => v;
void _serverToWire;
void _wireToServer;

const view: ApprovalCardView = {
  tool: "mcp__soleur_platform__email_send",
  title: "Your agent wants to send an email",
  verbPhrase: "send an email",
  fields: [{ label: "To", value: "maria@example.test", kind: "text" }],
  consequence: "Your agent can send an email once, if you ask it to try again. Valid in this conversation only.",
  singleUse: "One-time · this exact email",
  noun: "email",
  approveLabel: "Approve",
  denyLabel: "Deny",
  danger: false,
};

type Req = Extract<WSMessage, { type: "approval_request" }>;
const req = (over: Partial<Req> = {}): Req => ({
  type: "approval_request",
  approvalId: APPROVAL_ID,
  conversationId: CONV,
  toolName: view.tool,
  view,
  status: "pending",
  expiresAt: "2030-01-01T00:00:00.000Z",
  requestCount: 1,
  viewerRole: "owner",
  ...over,
});
const status = (s: "pending" | "approved" | "rejected" | "expired" | "consumed", outcome?: ApprovalDecideOutcomeWire): Extract<WSMessage, { type: "approval_status" }> => ({
  type: "approval_status",
  approvalId: APPROVAL_ID,
  conversationId: CONV,
  status: s,
  ...(outcome ? { outcome } : {}),
});

const streams = (e: [string, string][] = []) => new Map(e as [DomainLeaderId, string][]);
const thinking: ChatMessage = { id: "stream-cpo-1", role: "assistant", content: "", type: "text", leaderId: "cpo" as DomainLeaderId, state: "thinking" };

describe("approval_request", () => {
  test("appends a card keyed by approval id and settles a mid-turn bubble (no stuck Working badge)", () => {
    const r = applyStreamEvent([thinking], streams([["cpo", "stream-cpo-1"]]), req());
    expect(r.messages).toHaveLength(2);
    expect(r.messages[0]).toMatchObject({ type: "text", state: "done" });
    expect(r.messages[1]).toMatchObject({
      id: `approval-${APPROVAL_ID}`,
      type: "approval_request",
      approvalId: APPROVAL_ID,
      status: "pending",
      viewerRole: "owner",
      requestCount: 1,
    });
    expect(r.activeStreams.size).toBe(0);
    expect(r.timerAction).toEqual({ type: "clear_all" });
  });

  test("the content of a REST write is stored with the card (#13872)", () => {
    const rest = renderApprovalView(canonicalizeVendAction("rest", "api.github.com", restVend().fields));
    expect(rest.vend?.body?.entries).toHaveLength(1);
    const { messages } = applyStreamEvent([], streams(), req({ toolName: rest.tool, view: rest }));
    expect(messages[0]).toMatchObject({ type: "approval_request", view: rest });
  });

  test("a re-send for the same request updates the card in place and never stacks a duplicate", () => {
    const first = applyStreamEvent([], streams(), req());
    const second = applyStreamEvent(first.messages, first.activeStreams, req({ requestCount: 3, status: "approved" }));
    expect(second.messages.filter((m) => m.type === "approval_request")).toHaveLength(1);
    expect(second.messages[0]).toMatchObject({ requestCount: 3, status: "approved" });
  });

  test("a stale re-send never walks a terminal status back to pending", () => {
    const r1 = applyStreamEvent([], streams(), req());
    const r2 = applyStreamEvent(r1.messages, r1.activeStreams, status("rejected"));
    const r3 = applyStreamEvent(r2.messages, r2.activeStreams, req());
    expect(r3.messages[0]).toMatchObject({ status: "rejected" });
  });

  // #14596: the re-send can be built from a read that is older than the decision.
  test("a stale re-send never walks an approved card back to pending, and brings the server's wait flag", () => {
    const r1 = applyStreamEvent([], streams(), req());
    const r2 = applyStreamEvent(r1.messages, r1.activeStreams, status("approved", "decided"));
    const r3 = applyStreamEvent(r2.messages, r2.activeStreams, req({ agentWaiting: true }));
    expect(r3.messages[0]).toMatchObject({ status: "approved", decideOutcome: "decided", agentWaiting: true });
  });

  test("two different requests make two cards", () => {
    const a = applyStreamEvent([], streams(), req());
    const b = applyStreamEvent(a.messages, a.activeStreams, req({ approvalId: "00000000-0000-4000-8000-0000000000cc" }));
    expect(b.messages.filter((m) => m.type === "approval_request")).toHaveLength(2);
  });
});

describe("approval_status", () => {
  test("folds the status and the outcome of this socket's own decide into the card", () => {
    const a = applyStreamEvent([], streams(), req());
    const b = applyStreamEvent(a.messages, a.activeStreams, status("approved", "decided"));
    expect(b.messages[0]).toMatchObject({ type: "approval_request", status: "approved", decideOutcome: "decided" });
  });

  test("a later status without an outcome keeps the outcome the card already holds", () => {
    const a = applyStreamEvent([], streams(), req());
    const b = applyStreamEvent(a.messages, a.activeStreams, status("rejected", "conflict"));
    const c = applyStreamEvent(b.messages, b.activeStreams, status("rejected"));
    expect(c.messages[0]).toMatchObject({ decideOutcome: "conflict" });
  });

  test("a revoke folds into the card as rejected + revoked, and a stale approved re-send does not walk it back", () => {
    const a = applyStreamEvent([], streams(), req({ status: "approved" }));
    const b = applyStreamEvent(a.messages, a.activeStreams, status("rejected", "revoked"));
    expect(b.messages[0]).toMatchObject({ type: "approval_request", status: "rejected", decideOutcome: "revoked" });
    const c = applyStreamEvent(b.messages, b.activeStreams, req({ status: "approved", agentWaiting: true }));
    expect(c.messages[0]).toMatchObject({ status: "rejected", decideOutcome: "revoked", agentWaiting: false });
  });

  test("an unusable flag on a status frame is folded into the card and survives a later frame that omits it", () => {
    const a = applyStreamEvent([], streams(), req({ status: "approved" }));
    const b = applyStreamEvent(a.messages, a.activeStreams, { ...status("approved"), agentWaiting: false, unusable: true });
    expect(b.messages[0]).toMatchObject({ status: "approved", approvalUnusable: true });
    const c = applyStreamEvent(b.messages, b.activeStreams, status("approved"));
    expect(c.messages[0]).toMatchObject({ approvalUnusable: true });
  });

  test("a status for an unknown approval is a no-op", () => {
    const base: ChatMessage[] = [thinking];
    const r = applyStreamEvent(base, streams(), status("approved"));
    expect(r.messages).toBe(base);
  });

  test("a status frame never touches a review gate card that happens to carry the same id", () => {
    const gate: ChatMessage = { id: `gate-${APPROVAL_ID}`, role: "assistant", content: "q", type: "review_gate", gateId: APPROVAL_ID, question: "q", options: ["Approve", "Reject"] };
    const r = applyStreamEvent([gate], streams(), status("approved"));
    expect(r.messages[0]).toBe(gate);
  });
});

// #14596: the answer to a decision comes over HTTP and the agent's frames over the socket, so they can arrive in any order.
describe("approval_status: how a merge ended (#14893)", () => {
  const result = { result: "not_merged_github" as const, at: "2027-01-01T10:00:00.000Z" };
  const kept = (messages: ChatMessage[]) => (messages[0] as Extract<ChatMessage, { type: "approval_request" }>).mergeResult;

  test("the card keeps the result, over later frames and a re-sent card, and a later result replaces it", () => {
    let m = applyStreamEvent([], streams(), req()).messages;
    m = applyStreamEvent(m, streams(), status("consumed")).messages;
    expect(kept(m)).toBeUndefined();
    m = applyStreamEvent(m, streams(), { ...status("consumed"), mergeResult: result }).messages;
    expect(kept(m)).toEqual(result);
    m = applyStreamEvent(m, streams(), status("consumed")).messages;
    expect(kept(m)).toEqual(result);
    m = applyStreamEvent(m, streams(), req({ status: "approved" })).messages;
    expect(kept(m)).toEqual(result);
    m = applyStreamEvent(m, streams(), { ...status("consumed"), mergeResult: { ...result, result: "merged" } }).messages;
    expect(kept(m)).toEqual({ ...result, result: "merged" });
  });
});

describe("approval_status: two channels, one card", () => {
  type Status = Parameters<typeof status>[0];
  type Card = Extract<ChatMessage, { type: "approval_request" }>;
  type Frame = ReturnType<typeof status>;
  const play = (frames: Frame[], first: Partial<Req> = {}): Card[] => {
    let r = applyStreamEvent([], streams(), req({ agentWaiting: true, ...first }));
    return frames.map((f) => {
      r = applyStreamEvent(r.messages, r.activeStreams, f);
      return r.messages[0] as Card;
    });
  };
  const last = (frames: Frame[], first?: Partial<Req>) => play(frames, first).at(-1) as Card;

  test("the agent used the approval before the answer arrived: the card stays consumed and takes the outcome", () => {
    expect(last([{ ...status("consumed"), agentWaiting: false }, status("approved", "decided")])).toMatchObject({
      status: "consumed",
      decideOutcome: "decided",
      agentWaiting: false,
    });
  });

  test("a late answer to an earlier Approve does not undo a recorded revoke", () => {
    expect(last([status("rejected", "revoked"), status("approved", "decided")])).toMatchObject({ status: "rejected", decideOutcome: "revoked" });
  });

  test("I approve, another Owner takes it back: in both orders the card does not say that I denied it", () => {
    const approve = status("approved", "decided");
    const gate = { ...status("rejected"), agentWaiting: false };
    for (const seq of [[approve, gate], [gate, approve]]) {
      const c = last(seq);
      expect(c.status).toBe("rejected");
      expect(c.decideOutcome).toBeUndefined();
    }
    // The viewer's own Revoke says so itself, in both orders.
    const revoke = status("rejected", "revoked");
    for (const seq of [[approve, revoke, gate], [approve, gate, revoke]]) expect(last(seq)).toMatchObject({ status: "rejected", decideOutcome: "revoked" });
  });

  test("approved, then expired: the card knows it in both orders, and a late Revoke does not undo that", () => {
    const approve = status("approved", "decided");
    const gate = { ...status("expired"), agentWaiting: false };
    const lateRevoke = status("expired", "expired");
    for (const seq of [[approve, gate], [gate, approve], [approve, lateRevoke], [approve, gate, lateRevoke], [gate, approve, lateRevoke]]) {
      expect(last(seq)).toMatchObject({ status: "expired", expiredAfterApproval: true });
    }
    // A re-sent card keeps it. A request that nobody approved never gets it.
    let r = applyStreamEvent([], streams(), req());
    for (const f of [approve, lateRevoke, req()]) r = applyStreamEvent(r.messages, r.activeStreams, f);
    expect(r.messages[0]).toMatchObject({ status: "expired", expiredAfterApproval: true });
    // A re-sent card that says `approved` arrives after the expiry: the final status stays, and the approval is known.
    r = applyStreamEvent([], streams(), req());
    for (const f of [gate, req({ status: "approved" })]) r = applyStreamEvent(r.messages, r.activeStreams, f);
    expect(r.messages[0]).toMatchObject({ status: "expired", expiredAfterApproval: true });
    // Approved somewhere else: only the answer to this viewer's own click says so.
    expect(last([{ ...lateRevoke, expiredAfterApproval: true }])).toMatchObject({ status: "expired", expiredAfterApproval: true });
    expect(last([gate, { ...lateRevoke, expiredAfterApproval: true }])).toMatchObject({ status: "expired", expiredAfterApproval: true });
    for (const seq of [[gate], [lateRevoke], [gate, lateRevoke]]) expect(last(seq).expiredAfterApproval).toBeFalsy();
  });

  test("an approved card whose agent stopped waiting stays approved and is no longer 'waiting'", () => {
    expect(last([status("approved", "decided"), { ...status("pending"), agentWaiting: false }])).toMatchObject({
      status: "approved",
      decideOutcome: "decided",
      agentWaiting: false,
    });
  });

  test.each([["stale"], ["broker_off"]] as const)("a late %s answer never marks a card that is already decided", (outcome) => {
    for (const s of ["approved", "rejected", "expired", "consumed"] as const) {
      const c = last([status(s), status("pending", outcome)]);
      expect(c.status).toBe(s);
      expect(c.decideOutcome).toBeUndefined();
    }
    expect(last([status("pending", outcome)])).toMatchObject({ status: "pending", decideOutcome: outcome });
  });

  test("for every order of up to three events: a final status stays, approved never becomes pending, a refused event replaces no outcome", () => {
    const FINAL: Status[] = ["rejected", "expired", "consumed"];
    const events: Frame[] = (["pending", "approved", ...FINAL] as Status[]).flatMap((s) =>
      ([undefined, "decided", "revoked", "conflict", "already_decided", "stale", "broker_off"] as const).map((o) => status(s, o)),
    );
    let checked = 0;
    for (const a of events) for (const b of events) for (const c of events) {
      const seq = [a, b, c];
      const cards = play(seq);
      let prev: { status: Status; decideOutcome?: ApprovalDecideOutcomeWire } = { status: "pending" };
      cards.forEach((card, i) => {
        const e = seq[i];
        const refused = e.status !== prev.status && (FINAL.includes(prev.status) || (prev.status === "approved" && e.status === "pending"));
        const passing = e.outcome === "stale" || e.outcome === "broker_off";
        const takenBack = (prev.status === "approved" && e.status === "rejected") || (prev.status === "rejected" && e.status === "approved");
        const expected = refused
          ? { status: prev.status, outcome: prev.decideOutcome ?? (passing || takenBack ? undefined : e.outcome) }
          : { status: e.status, outcome: e.outcome ?? (takenBack ? undefined : prev.decideOutcome) };
        if (card.status !== expected.status || card.decideOutcome !== expected.outcome) {
          throw new Error(`after ${JSON.stringify(seq.slice(0, i + 1))}: ${card.status}/${card.decideOutcome}`);
        }
        const lapsed = card.status === "expired" && seq.slice(0, i + 1).some((x) => x.status === "approved");
        if ((card.expiredAfterApproval === true) !== lapsed) {
          throw new Error(`after ${JSON.stringify(seq.slice(0, i + 1))}: expiredAfterApproval ${card.expiredAfterApproval}`);
        }
        prev = { status: card.status, decideOutcome: card.decideOutcome };
        checked += 1;
      });
    }
    expect(checked).toBe(3 * events.length ** 3);
  });
});

describe("agentWaiting (honest approved states, wireframes 04C vs 04D)", () => {
  test("a card carries the server's wait flag; absent means the agent is NOT waiting (the safe reading)", () => {
    const waiting = applyStreamEvent([], streams(), req({ agentWaiting: true }));
    expect(waiting.messages[0]).toMatchObject({ agentWaiting: true });
    const absent = applyStreamEvent([], streams(), req());
    expect(absent.messages[0]).toMatchObject({ agentWaiting: false });
  });

  test("a status frame updates the wait flag when it carries one and keeps it when it does not", () => {
    const a = applyStreamEvent([], streams(), req({ agentWaiting: true }));
    const b = applyStreamEvent(a.messages, a.activeStreams, { ...status("pending"), agentWaiting: false });
    expect(b.messages[0]).toMatchObject({ agentWaiting: false, status: "pending" });
    const c = applyStreamEvent(a.messages, a.activeStreams, status("approved"));
    expect(c.messages[0]).toMatchObject({ agentWaiting: true, status: "approved" });
  });

  test("an unknown wait stays unknown until a frame says something about the wait", () => {
    const a = applyStreamEvent([], streams(), req({ agentWaiting: true }));
    const b = applyStreamEvent(a.messages, a.activeStreams, { ...status("approved", "decided"), agentWaiting: false, agentWaitUnknown: true });
    expect(b.messages[0]).toMatchObject({ agentWaiting: false, agentWaitUnknown: true });
    const kept = applyStreamEvent(b.messages, b.activeStreams, status("approved"));
    expect(kept.messages[0]).toMatchObject({ agentWaitUnknown: true });
    const known = applyStreamEvent(b.messages, b.activeStreams, { ...status("approved"), agentWaiting: false });
    expect((known.messages[0] as { agentWaitUnknown?: boolean }).agentWaitUnknown).toBeUndefined();
  });

  test("a stale re-send of a card whose request already reached a terminal status is not 'waiting'", () => {
    const a = applyStreamEvent([], streams(), req({ agentWaiting: true }));
    const b = applyStreamEvent(a.messages, a.activeStreams, status("rejected"));
    const c = applyStreamEvent(b.messages, b.activeStreams, req({ agentWaiting: true }));
    expect(c.messages[0]).toMatchObject({ status: "rejected", agentWaiting: false });
  });

  test.each([
    ["pending", true],
    ["pending", false],
    ["approved", true],
    ["approved", false],
  ] as const)("a re-send (%s, waiting %s) of an approved card stays approved, takes the wait from the frame and keeps 'unusable'", (sent, waiting) => {
    const a = applyStreamEvent([], streams(), req({ agentWaiting: true }));
    const b = applyStreamEvent(a.messages, a.activeStreams, { ...status("approved", "decided"), agentWaiting: false, agentWaitUnknown: true });
    const resent = req({ status: sent, agentWaiting: waiting });
    const c = applyStreamEvent(b.messages, b.activeStreams, resent);
    expect(c.messages[0]).toMatchObject({ status: "approved", decideOutcome: "decided", agentWaiting: waiting });
    expect((c.messages[0] as { agentWaitUnknown?: boolean }).agentWaitUnknown).toBeUndefined();
    expect((c.messages[0] as { approvalUnusable?: boolean }).approvalUnusable).toBeUndefined();
    const d = applyStreamEvent(b.messages, b.activeStreams, { ...status("approved"), agentWaiting: false, unusable: true });
    expect(applyStreamEvent(d.messages, d.activeStreams, resent).messages[0]).toMatchObject({ status: "approved", approvalUnusable: true });
  });

  test("a re-send keeps the outcome of this socket's own decide (a conflict does not vanish on reattach)", () => {
    const a = applyStreamEvent([], streams(), req());
    const b = applyStreamEvent(a.messages, a.activeStreams, status("approved", "conflict"));
    const c = applyStreamEvent(b.messages, b.activeStreams, req({ status: "approved" }));
    expect(c.messages[0]).toMatchObject({ decideOutcome: "conflict" });
  });

  // #11637 PR-3b2 review (nextjs P2-1): `broker_off` reports a passing condition. Reattach re-sends a vend card only when the
  // broker reads on again, so the re-sent card must offer Approve again instead of staying Deny-only.
  test("a re-send drops a broker_off outcome (the broker reads on again), while a status frame without an outcome keeps it", () => {
    const a = applyStreamEvent([], streams(), req());
    const b = applyStreamEvent(a.messages, a.activeStreams, status("pending", "broker_off"));
    expect(b.messages[0]).toMatchObject({ decideOutcome: "broker_off" });
    const kept = applyStreamEvent(b.messages, b.activeStreams, status("pending"));
    expect(kept.messages[0]).toMatchObject({ decideOutcome: "broker_off" });
    const c = applyStreamEvent(b.messages, b.activeStreams, req());
    expect(c.messages[0]).toMatchObject({ type: "approval_request", status: "pending" });
    expect((c.messages[0] as { decideOutcome?: unknown }).decideOutcome).toBeUndefined();
  });
});

describe("approval_request: withheld view and requester label (#9601)", () => {
  const WAITING = "An action in this conversation is waiting for an Owner's approval.";
  const redacted = (over: Partial<Req> = {}): Req => req({ view: null, toolName: "redacted", viewerRole: "member", ...over });
  const cardOf = (r: { messages: ChatMessage[] }) => r.messages.find((m) => m.type === "approval_request") as Extract<ChatMessage, { type: "approval_request" }>;

  test("a null view builds a card whose content is the fixed waiting copy (no action text)", () => {
    const r = applyStreamEvent([], streams(), redacted());
    const c = cardOf(r);
    expect(c.view).toBeNull();
    expect(c.content).toBe(WAITING);
    expect(c.toolName).toBe("redacted");
    expect(c.viewerRole).toBe("member");
    expect(JSON.stringify(c)).not.toContain("maria@example.test");
  });

  test("a full frame still uses the view title as content", () => {
    expect(cardOf(applyStreamEvent([], streams(), req())).content).toBe(view.title);
  });

  test("the requester label survives the reducer into the message (fresh card)", () => {
    expect(cardOf(applyStreamEvent([], streams(), req({ requester: "jane@example.com" }))).requester).toBe("jane@example.com");
    expect(cardOf(applyStreamEvent([], streams(), req({ requester: "you" }))).requester).toBe("you");
  });

  test("a frame without a requester carries no requester key", () => {
    expect(Object.hasOwn(cardOf(applyStreamEvent([], streams(), req())), "requester")).toBe(false);
  });

  test("the requester label survives an upsert, and a later frame without one clears the stale label", () => {
    const first = applyStreamEvent([], streams(), req({ requester: "jane@example.com" }));
    const second = applyStreamEvent(first.messages, first.activeStreams, req({ requester: "a workspace member" }));
    expect(cardOf(second).requester).toBe("a workspace member");
    const third = applyStreamEvent(second.messages, second.activeStreams, req());
    expect(cardOf(third).requester).toBeUndefined();
    expect(Object.hasOwn(cardOf(third), "requester")).toBe(false);
  });

  test("a redacted card is upgraded in place by a later full frame (one card, Approve-able Owner state)", () => {
    const first = applyStreamEvent([], streams(), redacted());
    const upgraded = applyStreamEvent(first.messages, first.activeStreams, req({ requester: "jane@example.com" }));
    expect(upgraded.messages.filter((m) => m.type === "approval_request")).toHaveLength(1);
    const c = cardOf(upgraded);
    expect(c.view).toEqual(view);
    expect(c.viewerRole).toBe("owner");
    expect(c.toolName).toBe(view.tool);
    expect(c.content).toBe(view.title);
    expect(c.requester).toBe("jane@example.com");
  });

  test("a full card replaced by a later redacted frame equals a freshly built redacted card (server's latest word wins; no leftover view, content or requester)", () => {
    const first = applyStreamEvent([], streams(), req({ requester: "jane@example.com" }));
    const replaced = applyStreamEvent(first.messages, first.activeStreams, redacted());
    const fresh = applyStreamEvent([], streams(), redacted());
    expect(cardOf(replaced)).toEqual(cardOf(fresh));
    expect(JSON.stringify(cardOf(replaced))).not.toContain("maria@example.test");
    expect(JSON.stringify(cardOf(replaced))).not.toContain("jane@example.com");
  });

  test("a redacted card stays pending after a decided request until expiry: no status frame reaches it, and a re-send of a redacted frame keeps it pending", () => {
    const first = applyStreamEvent([], streams(), redacted());
    const again = applyStreamEvent(first.messages, first.activeStreams, redacted());
    expect(cardOf(again).status).toBe("pending");
    expect(cardOf(again).content).toBe(WAITING);
  });

  test("two redacted cards share the toolName 'redacted', so the newer-request match is true; the banner itself renders only in pending_owner (card test)", async () => {
    const { hasNewerPendingRequest } = await import("../lib/approval-card-state");
    const a = applyStreamEvent([], streams(), redacted({ approvalId: "00000000-0000-4000-8000-0000000000b1" }));
    const b = applyStreamEvent(a.messages, a.activeStreams, redacted({ approvalId: "00000000-0000-4000-8000-0000000000b2" }));
    expect(hasNewerPendingRequest(b.messages, 0)).toBe(true);
  });
});
