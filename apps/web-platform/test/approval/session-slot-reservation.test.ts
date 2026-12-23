/**
 * Guard 1 of the #11534 plan (Closes #12657): at any instant the platform cards held plus the slots reserved by one
 * `createCanUseTool` instance number at most five, and every reservation is given back exactly once.
 *
 * Every case drives ONE `createCanUseTool` instance (the counters are per instance), over the real submit/read/consume
 * wrappers and the in-memory database. A held card stays open: its poll sleep never resolves, so it ends only through its
 * call signal or an Owner decision. Slots are freed through the per-call signal, never the session one, because a session
 * abort makes every later call deny before `submit`.
 *
 * Synthesized data only.
 */
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

const { log, mockWarn, mockReport, mockLogDecision } = vi.hoisted(() => ({
  log: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() },
  mockWarn: vi.fn(),
  mockReport: vi.fn(),
  mockLogDecision: vi.fn(),
}));
vi.mock("@/server/logger", () => ({ createChildLogger: () => log, default: log }));
vi.mock("@/server/permission-log", () => ({ logPermissionDecision: mockLogDecision }));
vi.mock("@/server/observability", () => ({ warnSilentFallback: mockWarn, reportSilentFallback: mockReport }));

import { createCanUseTool, type CanUseToolContext, type StatusGuard } from "@/server/permission-callback";
import {
  APPROVAL_ABORTED_DENY,
  APPROVAL_ABORTED_SPENT_DENY,
  APPROVAL_REJECTED_DENY,
  APPROVAL_SESSION_FULL_DENY,
  APPROVAL_TOO_MANY_PENDING_DENY,
  APPROVAL_UNAVAILABLE_DENY,
  GATE_READ_DEADLINE_MS,
} from "@/server/approval/gate-flow";
import type { ApprovalGateDeps } from "@/server/approval/gate-types";
import { checkGrant, ExecutionGrants } from "@/server/approval/grants";
import { consumeApproval, getApprovalStatus, submitApprovalRequest, type SubmitResult } from "@/server/approval/service";
import { clearAllWaiters, wakeWaiter } from "@/server/approval/waiters";
import { FakeDb } from "./fake-db";
import { CONVERSATION_ID, SAMPLES, TOOLS, USER_ID, WORKSPACE_ID } from "./fixtures";

// Generous on purpose: these limits only end a hung case, so a loaded runner must not reach them.
vi.setConfig({ testTimeout: 10_000 });
const until = <T>(fn: () => T | Promise<T>): Promise<T> => vi.waitFor(fn, { timeout: 2_500 });

const CAP = 5; // MAX_PENDING_GATES in permission-callback.ts (module-private)
const CREATE_ISSUE = "mcp__soleur_platform__create_issue"; // gated, but not approval-required
const FULL = { behavior: "deny", message: APPROVAL_SESSION_FULL_DENY };

type Res = { behavior: string; message?: string };
type Frame = Record<string, unknown> & { type: string };

const deferred = <T,>() => {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => {
    resolve = r;
  });
  return { promise, resolve };
};
const never = <T,>() => new Promise<T>(() => {});
/** Let every already-runnable continuation finish (no real time is awaited by the code under test at that point). */
const settle = () => new Promise((r) => setTimeout(r, 10));

type Overrides = Partial<
  Pick<ApprovalGateDeps, "isEnabled" | "resolveServerDerived" | "submit" | "readStatus" | "viewerRole" | "readDeadlineMs">
>;

function setup(over: Overrides = {}) {
  const db = new FakeDb();
  const controller = new AbortController();
  const frames: Frame[] = [];
  const conversation = { status: "active" };
  const updateConversationStatus = vi.fn(async (_id: string, status: string, guard?: StatusGuard) => {
    if (guard && !(guard.onlyIfStatusIn as readonly string[]).includes(conversation.status)) return;
    conversation.status = status;
  });
  const grants = new ExecutionGrants();
  const isEnabled = vi.fn(over.isEnabled ?? (async () => true));
  const resolveServerDerived = vi.fn<ApprovalGateDeps["resolveServerDerived"]>(
    over.resolveServerDerived ??
      (async (tool) => {
        const server = SAMPLES[tool].server as Record<string, string>;
        return Object.keys(server).length ? server : undefined;
      }),
  );
  const submit = vi.fn<ApprovalGateDeps["submit"]>(over.submit ?? ((p) => submitApprovalRequest(db.client, p)));
  const readStatus = vi.fn<ApprovalGateDeps["readStatus"]>(
    over.readStatus ?? (async (id) => (await getApprovalStatus(db.client, id))?.status ?? null),
  );
  const viewerRole = vi.fn<ApprovalGateDeps["viewerRole"]>(over.viewerRole ?? (async () => "owner"));
  const approval: ApprovalGateDeps = {
    isEnabled,
    workspaceId: WORKSPACE_ID,
    grants,
    resolveServerDerived,
    submit,
    readStatus,
    consume: (p) => consumeApproval(db.client, p),
    viewerRole,
    readDeadlineMs: over.readDeadlineMs,
    waitOptions: { sleep: () => never() },
  };
  const abortableReviewGate = vi.fn(
    (...a: unknown[]) =>
      new Promise<string>((_resolve, reject) => {
        (a[2] as AbortSignal).addEventListener("abort", () => reject(new Error("aborted")), { once: true });
      }),
  );
  const ctx = {
    userId: USER_ID,
    conversationId: CONVERSATION_ID,
    leaderId: "cto",
    workspacePath: "/tmp/ws",
    platformToolNames: [...Object.values(TOOLS), CREATE_ISSUE],
    pluginMcpServerNames: [],
    repoOwner: "example-org",
    repoName: "example-repo",
    session: { abort: controller, reviewGateResolvers: new Map(), sessionId: null },
    controllerSignal: controller.signal,
    deps: {
      abortableReviewGate,
      sendToClient: vi.fn((_u: string, m: Frame) => {
        frames.push(m);
        return true;
      }),
      notifyOfflineUser: vi.fn().mockResolvedValue(true),
      updateConversationStatus,
      approval,
    },
  } as unknown as CanUseToolContext;
  const canUseTool = createCanUseTool(ctx);

  /** One call with its own abort controller. */
  const call = (tool: string, input: Record<string, unknown>) => {
    const ctl = new AbortController();
    const result = canUseTool(tool, input, { signal: ctl.signal, toolUseID: "t", requestId: "r" } as never) as Promise<Res>;
    return { result, ctl, free: async () => (ctl.abort(), await result) };
  };
  /** A share request for its own document: a distinct action, so a distinct approval id and card. */
  const share = (name: string) => call(TOOLS.kbShareCreate, doc(name));
  const cards = (type = "approval_request") => frames.filter((f) => f.type === type);
  /** Approval cards whose wait has started: the slot moved from "reserved" to "held". */
  const held = () => new Set(readStatus.mock.calls.map((c) => c[0])).size;
  /** Open `n` approval cards one after another, each held before the next starts. */
  const open = async (n: number, prefix = "held") => {
    const out: Array<ReturnType<typeof call>> = [];
    for (let i = 0; i < n; i++) {
      const before = held();
      out.push(share(`${prefix}-${i}`));
      await until(() => expect(held()).toBe(before + 1));
    }
    return out;
  };
  const decide = (index: number, status: "approved" | "rejected") => {
    const id = cards()[index].approvalId as string;
    db.decide(id, status);
    wakeWaiter(id, status);
  };
  return { db, controller, grants, approval, isEnabled, resolveServerDerived, submit, readStatus, viewerRole, abortableReviewGate, updateConversationStatus, frames, call, share, cards, held, open, decide };
}
type Harness = ReturnType<typeof setup>;

const doc = (name: string) => ({ documentPath: `knowledge-base/${name}.md` });
const opsOf = (mock: typeof mockWarn, op: string) =>
  mock.mock.calls.map((c) => c[1] as { op?: string; extra: Record<string, unknown> }).filter((o) => o.op === op);
const tooManyLogs = () =>
  log.warn.mock.calls.map((c) => c[0] as Record<string, unknown>).filter((f) => f?.decision === "platform-gate-too-many-pending");
/** Takes the grant for these arguments (read once): "granted" only if the gate wrote one. */
const granted = (h: Harness, name: string) => checkGrant(h.grants, TOOLS.kbShareCreate, doc(name)).kind === "granted";

/** Park the next `n` calls in the server-derived step, i.e. after the first cap check and before the reservation. */
function park(h: Harness, n: number) {
  const gates = Array.from({ length: n }, () => deferred<undefined>());
  for (const g of gates) h.resolveServerDerived.mockImplementationOnce(() => g.promise);
  return gates;
}

beforeEach(() => {
  vi.clearAllMocks();
  clearAllWaiters();
});
afterEach(() => {
  vi.useRealTimers();
  clearAllWaiters();
});

describe("two calls racing for the last slot", () => {
  test("resumed in one tick: one submits and the other is refused before submit", async () => {
    const h = setup();
    await h.open(CAP - 1);
    const [a, b] = park(h, 2);
    // The winner stays inside submit, so nothing but the reservation can hold its slot.
    h.submit.mockImplementationOnce(() => never());
    const calls = [h.share("race-a"), h.share("race-b")];
    await until(() => expect(h.resolveServerDerived).toHaveBeenCalledTimes(CAP + 1));
    a.resolve(undefined);
    b.resolve(undefined);
    expect(await Promise.race([calls[0].result, calls[1].result])).toEqual(FULL);
    await settle();
    expect(h.submit).toHaveBeenCalledTimes(CAP);
    expect(h.db.rows).toHaveLength(CAP - 1);
    const reports = opsOf(mockWarn, "approval-cap-reached");
    expect(reports).toHaveLength(1);
    expect(reports[0].extra.scope).toBe("session");
    expect(tooManyLogs()).toEqual([expect.objectContaining({ stage: "reserve", held: CAP - 1, reserved: 1, conversationId: CONVERSATION_ID })]);
    expect(tooManyLogs()[0]).not.toHaveProperty("repo"); // Privacy Policy 4.15 does not list it
    expect(mockLogDecision.mock.calls).toEqual([["canUseTool-platform-gated", TOOLS.kbShareCreate, "deny", "too many approvals waiting in this session"]]);
    expect([granted(h, "race-a"), granted(h, "race-b")]).toEqual([false, false]);
  });

  test("three calls racing for two slots: every call is counted, not only the first", async () => {
    const h = setup();
    await h.open(CAP - 2);
    const gates = park(h, 3);
    h.submit.mockImplementationOnce(() => never()).mockImplementationOnce(() => never());
    const calls = ["race-a", "race-b", "race-c"].map((n) => h.share(n));
    await until(() => expect(h.resolveServerDerived).toHaveBeenCalledTimes(CAP + 1));
    for (const g of gates) g.resolve(undefined);
    expect(await Promise.race(calls.map((c) => c.result))).toEqual(FULL);
    await settle();
    expect(h.submit).toHaveBeenCalledTimes(CAP);
  });

  test("resumed separately with one card released between: both submit", async () => {
    const h = setup();
    const holders = await h.open(CAP - 1);
    const [a, b] = park(h, 2);
    h.share("race-a");
    h.share("race-b");
    await until(() => expect(h.resolveServerDerived).toHaveBeenCalledTimes(CAP + 1));
    a.resolve(undefined);
    await until(() => expect(h.held()).toBe(CAP));
    await holders[0].free();
    b.resolve(undefined);
    await until(() => expect(h.held()).toBe(CAP + 1));
    expect(h.submit).toHaveBeenCalledTimes(CAP + 1);
    expect(opsOf(mockWarn, "approval-cap-reached")).toEqual([]);
  });
});

describe("every early exit gives its slot back exactly once and allows nothing it should not", () => {
  const ID = "00000000-0000-4000-8000-0000000000aa";
  const CASES: Array<{ name: string; result: () => Promise<SubmitResult>; message: string | null; abort?: boolean; stuckRead?: boolean }> = [
    { name: "submit throws", result: () => Promise.reject(new Error("db down")), message: APPROVAL_UNAVAILABLE_DENY },
    { name: "a database cap", result: async () => ({ kind: "cap_reached", scope: "conversation" }), message: APPROVAL_TOO_MANY_PENDING_DENY },
    { name: "consume rejected", result: async () => ({ kind: "consume_rejected", approvalId: ID, reason: "rpc_error" }), message: APPROVAL_UNAVAILABLE_DENY },
    {
      name: "consume rejected and the status read never settles",
      result: async () => ({ kind: "consume_rejected", approvalId: ID, reason: "not_approved" }),
      message: APPROVAL_REJECTED_DENY,
      stuckRead: true,
    },
    {
      name: "not waitable",
      result: async () => ({ kind: "not_waitable", approval: { id: ID, status: "rejected" }, requestCount: 1 }) as unknown as SubmitResult,
      message: APPROVAL_UNAVAILABLE_DENY,
    },
    { name: "released with the call aborted", result: async () => ({ kind: "released", approvalId: ID, requestCount: 1 }), message: APPROVAL_ABORTED_SPENT_DENY, abort: true },
    { name: "released", result: async () => ({ kind: "released", approvalId: ID, requestCount: 1 }), message: null },
  ];

  test.each(CASES)(
    "$name",
    async ({ result, message, abort, stuckRead }) => {
      const h = setup({ readDeadlineMs: 20 });
      await h.open(CAP - 1);
      const gate = deferred<void>();
      h.submit.mockImplementationOnce(() => gate.promise.then(result));
      if (stuckRead) h.readStatus.mockImplementationOnce(() => never());
      const early = h.share("early");
      await until(() => expect(h.submit).toHaveBeenCalledTimes(CAP));
      if (abort) early.ctl.abort();
      gate.resolve();
      const res = await early.result;

      const hasGrant = granted(h, "early");
      if (message === null) {
        // `submit` consumed the approval itself: this is the one exit that may allow, with exactly one grant.
        expect(res.behavior).toBe("allow");
        expect(hasGrant).toBe(true);
        expect(h.grants.size()).toBe(0);
      } else {
        expect(res).toEqual({ behavior: "deny", message });
        expect(hasGrant).toBe(false);
      }
      const unread = opsOf(mockWarn, "approval-wait-read-failed").map((o) => [o.extra.stage, o.extra.cause, o.extra.code]);
      expect(unread).toEqual(stuckRead ? [["refine-consume", "timeout", "read_timeout"]] : []);
      // The slot is back (the next call is held) and it came back once (the one after is refused).
      h.share("next");
      await until(() => expect(h.db.rows).toHaveLength(CAP));
      await until(() => expect(h.cards()).toHaveLength(CAP));
      expect(await h.share("over").result).toEqual(FULL);
    },
  );
});

describe("the status read after a refused consume is bounded", () => {
  const refused = async (): Promise<SubmitResult> => ({ kind: "consume_rejected", approvalId: "00000000-0000-4000-8000-0000000000aa", reason: "not_approved" });

  test("the default deadline is 5 s", async () => {
    vi.useFakeTimers();
    const h = setup({ submit: refused, readStatus: () => never() });
    const done = vi.fn();
    void h.share("a").result.then(done);
    await vi.advanceTimersByTimeAsync(4_999);
    expect(h.readStatus).toHaveBeenCalledTimes(1);
    expect(done).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(1);
    expect(done.mock.calls).toEqual([[{ behavior: "deny", message: APPROVAL_REJECTED_DENY }]]);
  });

  test("an abort ends it at once and is not reported as a failed read", async () => {
    const h = setup({ submit: refused, readStatus: () => never(), readDeadlineMs: 60_000 });
    const stuck = h.share("a");
    await until(() => expect(h.readStatus).toHaveBeenCalledTimes(1));
    expect((await stuck.free()).behavior).toBe("deny");
    expect(opsOf(mockWarn, "approval-wait-read-failed")).toEqual([]);
  });

  test("a read that throws keeps the denial text and is reported", async () => {
    const h = setup({ submit: refused, readStatus: () => Promise.reject(Object.assign(new Error("secret"), { code: "XX000" })) });
    expect(await h.share("a").result).toEqual({ behavior: "deny", message: APPROVAL_REJECTED_DENY });
    expect(opsOf(mockWarn, "approval-wait-read-failed").map((o) => [o.extra.stage, o.extra.code])).toEqual([["refine-consume", "XX000"]]);
  });
});

describe("a held card counts once", () => {
  test("a call made at any step of the hand-over from the reserved slot to the held card is refused", async () => {
    const h = setup();
    await h.open(CAP - 1);
    const probes: Array<Promise<Res>> = [];
    const heldAt: number[] = [];
    h.viewerRole.mockImplementationOnce(async () => {
      // One gated call per microtask, from the role read until well after the card is held.
      void (async () => {
        for (let i = 0; i < 60; i++) {
          heldAt.push(h.held());
          probes.push(h.call(CREATE_ISSUE, { title: `p${i}`, body: "b" }).result);
          await null;
        }
      })();
      return "owner";
    });
    h.share("fifth");
    await until(() => expect(h.held()).toBe(CAP));
    await until(() => expect(probes).toHaveLength(60));
    await settle();
    expect(h.cards("review_gate")).toEqual([]);
    expect(await Promise.all(probes)).toEqual(probes.map(() => FULL));
    // The probes really span the hand-over: the first ran before the card was held, the last after.
    expect([heldAt[0], heldAt.at(-1)]).toEqual([CAP - 1, CAP]);
  });

  test("two gated calls outside the approval flow started together at four held: one card, one refusal", async () => {
    const h = setup();
    await h.open(CAP - 1);
    const calls = ["a", "b"].map((title) => h.call(CREATE_ISSUE, { title, body: "b" }));
    await settle();
    expect(h.cards("review_gate")).toHaveLength(1);
    expect(await Promise.race(calls.map((c) => c.result))).toEqual(FULL);
  });

  test("five cards opened one after another are all held, a sixth is refused, and the status is written once each way", async () => {
    const h = setup();
    const holders = await h.open(CAP);
    expect(h.cards()).toHaveLength(CAP);
    expect(await h.share("sixth").result).toEqual(FULL);
    expect(tooManyLogs()).toEqual([expect.objectContaining({ held: CAP, reserved: 0, conversationId: CONVERSATION_ID })]);
    for (const x of holders) expect(await x.free()).toEqual({ behavior: "deny", message: APPROVAL_ABORTED_DENY });
    expect(h.updateConversationStatus.mock.calls.map((c) => c[1])).toEqual(["waiting_for_user", "active"]);
  });

  test("after one of five is answered a sixth is held and a seventh is refused", async () => {
    const h = setup();
    const holders = await h.open(CAP);
    h.decide(0, "approved");
    expect((await holders[0].result).behavior).toBe("allow");
    await h.open(1, "sixth");
    expect(await h.share("seventh").result).toEqual(FULL);
    expect(h.submit).toHaveBeenCalledTimes(CAP + 1);
  });

  test("five different tools are held together, and a sixth after one is answered", async () => {
    const h = setup();
    const tools = [TOOLS.emailSend, TOOLS.emailReply, TOOLS.pushBranch, TOOLS.createPr, TOOLS.triggerWorkflow];
    const calls = tools.map((t) => h.call(t, structuredClone(SAMPLES[t].input)));
    await until(() => expect(h.held()).toBe(CAP));
    h.decide(0, "rejected");
    expect(await Promise.race(calls.map((c) => c.result))).toEqual({ behavior: "deny", message: APPROVAL_REJECTED_DENY });
    await h.open(1, "sixth");
    expect(h.cards()).toHaveLength(CAP + 1);
  });
});

describe("the role read before the card is bounded", () => {
  test(
    "a role read that never settles: the card goes out read-only and the timeout is reported",
    async () => {
      const h = setup({ viewerRole: () => never(), readDeadlineMs: 20 });
      h.share("a");
      await until(() => expect(h.held()).toBe(1));
      expect(h.cards()[0].viewerRole).toBe("member");
      const reports = opsOf(mockWarn, "approval-viewer-role-failed");
      expect(reports).toHaveLength(1);
      expect(reports[0].extra).toMatchObject({ cause: "timeout", code: "role_read_timeout" });
    },
  );

  test(
    "an abort during the role read denies, reports no role failure and frees the slot",
    async () => {
      const h = setup({ readDeadlineMs: 60_000 });
      await h.open(CAP - 1);
      h.viewerRole.mockImplementationOnce(() => never());
      const stuck = h.share("stuck");
      await until(() => expect(h.viewerRole).toHaveBeenCalledTimes(CAP));
      expect(await stuck.free()).toEqual({ behavior: "deny", message: APPROVAL_ABORTED_DENY });
      expect(opsOf(mockWarn, "approval-viewer-role-failed")).toEqual([]);
      const before = h.held();
      h.share("next");
      await until(() => expect(h.held()).toBe(before + 1));
    },
  );

  test("a session abort during the role read denies at once", async () => {
    const h = setup({ viewerRole: () => never(), readDeadlineMs: 60_000 });
    const stuck = h.share("stuck");
    await until(() => expect(h.viewerRole).toHaveBeenCalledTimes(1));
    h.controller.abort();
    expect(await stuck.result).toEqual({ behavior: "deny", message: APPROVAL_ABORTED_DENY });
  });

  test("the default deadline is 5 s", async () => {
    vi.useFakeTimers();
    expect(GATE_READ_DEADLINE_MS).toBe(5_000);
    const h = setup({ viewerRole: () => never() });
    h.share("a");
    await vi.advanceTimersByTimeAsync(4_999);
    expect(h.viewerRole).toHaveBeenCalledTimes(1);
    expect(h.cards()).toHaveLength(0);
    await vi.advanceTimersByTimeAsync(1);
    expect(h.cards().map((c) => c.viewerRole)).toEqual(["member"]);
  });
});

describe("both cap checks count reservations", () => {
  test("four held and one parked in submit: a gated call outside the approval flow is refused with no card", async () => {
    const h = setup();
    await h.open(CAP - 1);
    h.submit.mockImplementationOnce(() => never());
    h.share("parked");
    await until(() => expect(h.submit).toHaveBeenCalledTimes(CAP));
    expect(await h.call(CREATE_ISSUE, { title: "t", body: "b" }).result).toEqual(FULL);
    expect(h.cards("review_gate")).toEqual([]);
    expect(tooManyLogs()).toEqual([expect.objectContaining({ held: CAP - 1, reserved: 1, conversationId: CONVERSATION_ID })]);
  });

  test("a legacy card is refused after its role read when a reservation took the last slot", async () => {
    const h = setup();
    for (let i = 0; i < CAP - 1; i++) h.call(CREATE_ISSUE, { title: `t${i}`, body: "b" });
    await until(() => expect(h.abortableReviewGate).toHaveBeenCalledTimes(CAP - 1));
    // The first call reads the flag as off and waits in its Owner check.
    const role = deferred<"owner" | "member">();
    h.isEnabled.mockResolvedValueOnce(false);
    h.viewerRole.mockImplementationOnce(() => role.promise);
    const legacy = h.share("legacy");
    await until(() => expect(h.viewerRole).toHaveBeenCalledTimes(1));
    // The second reads it as on and reserves the fifth slot.
    h.submit.mockImplementationOnce(() => never());
    h.share("reserving");
    await until(() => expect(h.submit).toHaveBeenCalledTimes(1));
    role.resolve("owner");
    expect(await legacy.result).toEqual(FULL);
    expect(h.cards("review_gate")).toHaveLength(CAP - 1);
    expect(tooManyLogs()).toEqual([expect.objectContaining({ stage: "after-role-read", held: CAP - 1, reserved: 1 })]);
  });
});

test("an approved re-ask refused for a full session keeps its approval, and succeeds once a slot is free", async () => {
  const h = setup();
  const [first] = await h.open(1, "approved");
  await first.free();
  h.db.decide(h.db.rows[0].id, "approved");
  const holders = await h.open(CAP - 1);
  const [gate] = park(h, 1);
  const reask = h.share("approved-0");
  await until(() => expect(h.resolveServerDerived).toHaveBeenCalledTimes(CAP + 1));
  await h.open(1, "fifth");
  const submits = h.submit.mock.calls.length;
  const cardsBefore = h.cards().length;
  gate.resolve(undefined);
  expect(await reask.result).toEqual(FULL);
  expect(h.submit).toHaveBeenCalledTimes(submits);
  expect(h.db.rows[0].status).toBe("approved");
  await holders[0].free();
  expect((await h.share("approved-0").result).behavior).toBe("allow");
  expect(h.db.rows[0].status).toBe("consumed");
  expect(h.cards()).toHaveLength(cardsBefore);
});
