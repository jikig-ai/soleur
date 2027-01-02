// #11637 PR-3b2 (CTO G13; memo section 15 items 2 and 8; AC-L13b): the hook's end of the channel. Every core dependency is a
// channel request; the dispatcher fills the binding (no request carries workspace or conversation); audits carry B-4 keys
// only; any schema miss, second handshake, stray reply or closed channel fails the channel closed. Synthesized values only.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { ApprovalServiceError, createInterceptor } from "@/server/credential-broker/intercept";
import { VEND_CONSUME_DEADLINE_MS, VEND_CREATE_DEADLINE_MS, VEND_FLAG_READ_DEADLINE_MS, VEND_LIST_DEADLINE_MS, VEND_WEB_READ_DEADLINE_MS } from "@/server/credential-broker/vend-limits";
import { createHookChannel, CHANNEL_REQUEST_TIMEOUT_MS } from "@/server/egress-adapters/iron-proxy/channel-client";
import { IRON_PROXY_CAPABILITIES } from "@/server/egress-adapters/iron-proxy/handler";
import { CHANNEL_PROTOCOL_VERSION as v, encodeFrame, HookMessageSchema, type DispatcherMessage, type HookMessage } from "@/server/egress-chain/protocol";
import { restVend } from "../../helpers/vend-rest-fixture";

const U = (n: number) => `0000000${n}-0000-4000-8000-00000000000${n}`;
const SUBKEY = Buffer.alloc(32, 9);
const HANDSHAKE: Extract<DispatcherMessage, { type: "handshake" }> = {
  v,
  type: "handshake",
  session: { binding: { sessionId: U(1), workspaceId: U(2), conversationId: U(3), requesterUserId: U(4) }, repositories: ["acme/widgets"], repositoryIds: [4242], defaultBranch: "Trunk", credentialStandIn: "soleur-stand-in-synthesized" },
  subkey: SUBKEY.toString("base64"),
  routerVerifier: "c".repeat(64),
};

function harness() {
  const sent: HookMessage[] = [];
  let failedCalls = 0;
  const ch = createHookChannel({
    write: (frame) => {
      expect(frame.endsWith("\n")).toBe(true);
      const parsed = HookMessageSchema.safeParse(JSON.parse(frame));
      expect(parsed.success, frame).toBe(true);
      sent.push(parsed.data as HookMessage);
    },
    onFailed: () => {
      failedCalls++;
    },
  });
  const reply = (m: DispatcherMessage) => ch.receive(encodeFrame(m));
  return { ch, sent, reply, failedCalls: () => failedCalls };
}

const lastId = (sent: HookMessage[]) => (sent.at(-1) as { id: number }).id;

describe("handshake", () => {
  it("resolves with the handshake; a probe is answered probe.ok with its id", async () => {
    const { ch, sent, reply } = harness();
    reply(HANDSHAKE);
    expect(await ch.handshake).toEqual(HANDSHAKE);
    reply({ v, type: "probe", id: 42 });
    expect(sent).toEqual([{ v, type: "probe.ok", id: 42 }]);
  });
  // Null must arrive as null: any name in its place would let a push to the real default branch reach the Owner, unless that is `main` or
  // `master`, which are always refused (#14893, Guard 4).
  it("an unknown default branch stays null", async () => {
    const { ch, reply } = harness();
    const unread = { ...HANDSHAKE, session: { ...HANDSHAKE.session, defaultBranch: null } };
    reply(unread);
    expect(await ch.handshake).toEqual(unread);
  });

  it("a second handshake fails the channel (only one binding per hook)", async () => {
    const { ch, reply, failedCalls } = harness();
    reply(HANDSHAKE);
    reply(HANDSHAKE);
    expect(ch.failed).toBe(true);
    expect(failedCalls()).toBe(1);
  });
  it("a schema miss before the handshake rejects the handshake and fails the channel", async () => {
    const { ch, failedCalls } = harness();
    ch.receive(`${JSON.stringify({ ...HANDSHAKE, token: "ghs_synthesized" })}\n`);
    await expect(ch.handshake).rejects.toThrow();
    expect(failedCalls()).toBe(1);
  });
  it("a closed channel rejects the handshake", async () => {
    const { ch } = harness();
    ch.close();
    await expect(ch.handshake).rejects.toThrow();
  });
});

describe("deps over the channel", () => {
  it("readFlag and readWebAccess send no binding field and resolve the reply", async () => {
    const { ch, sent, reply } = harness();
    const deps = ch.deps(HANDSHAKE);
    const flag = deps.readFlag({ workspaceId: U(9) });
    expect(sent.at(-1)).toEqual({ v, type: "readFlag", id: 1 });
    reply({ v, type: "readFlag.res", id: 1, flag: { on: false, subreason: "off" } });
    expect(await flag).toEqual({ on: false, subreason: "off" });
    const web = deps.readWebAccess();
    reply({ v, type: "readWebAccess.res", id: lastId(sent), on: true });
    expect(await web).toBe(true);
  });

  it("listLive sends no conversation and rebuilds the rows; error.res rethrows ApprovalServiceError with its code", async () => {
    const { ch, sent, reply } = harness();
    const deps = ch.deps(HANDSHAKE);
    const p = deps.listLive(U(8));
    expect(sent.at(-1)).toEqual({ v, type: "listLive", id: 1 });
    const row = { id: U(5), workspace_id: U(2), conversation_id: U(3), requested_by_user_id: U(4), tool_name: "credential_vend", action_sha256: "d".repeat(64), status: "approved" as const };
    reply({ v, type: "listLive.res", id: 1, rows: [{ approval: row, requestCount: 2 }] });
    expect(await p).toEqual([{ approval: row, requestCount: 2 }]);
    const q = deps.listLive(U(3));
    reply({ v, type: "error.res", id: lastId(sent), code: "PGRST301" });
    const err = await q.catch((e: unknown) => e);
    expect(err).toBeInstanceOf(ApprovalServiceError);
    expect((err as ApprovalServiceError).code).toBe("PGRST301");
  });

  it("consume sends the approval id and hash only; createVend sends only {kind, host, fields, bodyBytes}", async () => {
    const { ch, sent, reply } = harness();
    const deps = ch.deps(HANDSHAKE);
    const c = deps.consume({ id: U(5), hash: "e".repeat(64), conversationId: U(8) });
    expect(sent.at(-1)).toEqual({ v, type: "consume", id: 1, approvalId: U(5), hash: "e".repeat(64) });
    reply({ v, type: "consume.res", id: 1, result: { consumed: true } });
    expect(await c).toEqual({ consumed: true });
    const cv = deps.createVend({ kind: "rest", host: "api.github.com", fields: { method: "POST" }, bodyBytes: 2 });
    expect(sent.at(-1)).toEqual({ v, type: "createVend", id: 2, request: { kind: "rest", host: "api.github.com", fields: { method: "POST" }, bodyBytes: 2 } });
    reply({ v, type: "createVend.res", id: 2, outcome: { ok: false, reason: "cap", capScope: "conversation" } });
    expect(await cv).toEqual({ ok: false, reason: "cap", capScope: "conversation" });
  });

  it("audits carry only B-4 keys with string values; refused keeps its reason", () => {
    const { ch, sent } = harness();
    const deps = ch.deps(HANDSHAKE);
    deps.audit.vended({ session: U(3), outcome: "vended", ...({ path: "/repos/acme/widgets", token: "ghs_x" } as object) });
    deps.audit.refused({ session: U(3), reason: "no-approval", ...({ body: "x", host: 7 } as object) });
    expect(sent).toEqual([
      { v, type: "audit.vended", fields: { session: U(3), outcome: "vended" } },
      { v, type: "audit.refused", fields: { session: U(3), reason: "no-approval" } },
    ]);
  });

  it("randomId is a fresh UUID; actionHashKey is the handshake's 32-byte subkey, a copy each time", () => {
    const { ch } = harness();
    const deps = ch.deps(HANDSHAKE);
    expect(deps.randomId()).toMatch(/^[0-9a-f-]{36}$/);
    expect(deps.randomId()).not.toBe(deps.randomId());
    const k = deps.actionHashKey();
    expect(k.equals(SUBKEY)).toBe(true);
    k.fill(0);
    expect(deps.actionHashKey().equals(SUBKEY)).toBe(true);
  });

  it("fault sends the op only", () => {
    const { ch, sent } = harness();
    ch.fault("handler-catch");
    expect(sent).toEqual([{ v, type: "fault", op: "handler-catch" }]);
  });
});

describe("fail closed", () => {
  it("a reply to no pending request fails the channel and rejects everything pending", async () => {
    const { ch, reply, failedCalls } = harness();
    const deps = ch.deps(HANDSHAKE);
    const p = deps.readWebAccess();
    reply({ v, type: "readFlag.res", id: 99, flag: { on: true } });
    await expect(p).rejects.toThrow();
    expect(ch.failed).toBe(true);
    expect(failedCalls()).toBe(1);
    await expect(deps.readWebAccess()).rejects.toThrow();
  });
  it("a reply of the wrong type for its request fails the channel", async () => {
    const { ch, reply } = harness();
    const p = ch.deps(HANDSHAKE).readWebAccess();
    reply({ v, type: "readFlag.res", id: 1, flag: { on: true } });
    await expect(p).rejects.toThrow();
    expect(ch.failed).toBe(true);
  });
  it("a schema miss mid-session fails the channel; nothing more is sent", async () => {
    const { ch, sent } = harness();
    const p = ch.deps(HANDSHAKE).readFlag({ workspaceId: null });
    ch.receive('{"v":1,"type":"readFlag.res","id":1,"flag":{"on":true},"extra":1}\n');
    await expect(p).rejects.toThrow();
    const n = sent.length;
    ch.fault("uncaught");
    expect(sent.length).toBe(n);
  });
  it("the REST body that grows most in a frame crosses at the card's cap, whole, and the channel stays open (#13872)", async () => {
    const { ch, sent, reply } = harness();
    // Every byte of an escaped quote is escaped again in the frame: the worst case of a valid 64 KiB JSON body.
    const pad = 65_536 - '{"body":""}'.length;
    const write = restVend({ bodyText: `{"body":"${'\\"'.repeat(Math.floor(pad / 2))}${"a".repeat(pad % 2)}"}` });
    expect(write.bodyBytes).toBe(65_536);
    const p = ch.deps(HANDSHAKE).createVend({ kind: "rest", host: "api.github.com", fields: write.fields, bodyBytes: write.bodyBytes });
    expect(sent.at(-1)).toMatchObject({ type: "createVend", request: { fields: { body: write.fields.body } } });
    expect(ch.failed).toBe(false);
    reply({ v, type: "createVend.res", id: lastId(sent), outcome: { ok: false, reason: "cap", capScope: "conversation" } });
    expect(await p).toEqual({ ok: false, reason: "cap", capScope: "conversation" });
  });
  it("a request the schema refuses is never written: it rejects, and the channel stays up", async () => {
    // A raw writer that accepts anything, so only the channel's own validation can keep the frame off the wire.
    const frames: string[] = [];
    const ch = createHookChannel({ write: (f) => void frames.push(f), onFailed: () => {} });
    await expect(ch.deps(HANDSHAKE).createVend({ kind: "rest", host: "a".repeat(300), fields: {}, bodyBytes: 1 })).rejects.toThrow();
    expect(frames).toEqual([]);
    expect(ch.failed).toBe(false);
  });
  it("the injector-exit fault carries the exit's code and signal; a signal outside the closed set crosses as null", () => {
    const { ch, sent } = harness();
    ch.fault("injector-exit", { code: 2, signal: null });
    ch.fault("injector-exit", { code: null, signal: "SIGKILL" });
    ch.fault("injector-exit", { code: null, signal: "SIGNOTREAL" as NodeJS.Signals });
    ch.fault("injector-exit", { code: 300, signal: null });
    ch.fault("connect-refused");
    expect(sent).toEqual([
      { v, type: "fault", op: "injector-exit", code: 2, signal: null },
      { v, type: "fault", op: "injector-exit", code: null, signal: "SIGKILL" },
      { v, type: "fault", op: "injector-exit", code: null, signal: null },
      { v, type: "fault", op: "injector-exit", code: null, signal: null },
      { v, type: "fault", op: "connect-refused" },
    ]);
  });
  it("error.res on a non-list request rejects that request only", async () => {
    const { ch, reply } = harness();
    const p = ch.deps(HANDSHAKE).consume({ id: U(5), hash: "e".repeat(64), conversationId: U(3) });
    reply({ v, type: "error.res", id: 1 });
    await expect(p).rejects.toThrow();
    expect(ch.failed).toBe(false);
  });

  describe("timeouts", () => {
    beforeEach(() => vi.useFakeTimers());
    afterEach(() => vi.useRealTimers());
    it("a request with no reply rejects after CHANNEL_REQUEST_TIMEOUT_MS", async () => {
      const { ch } = harness();
      const p = ch.deps(HANDSHAKE).readWebAccess();
      const settled = p.then(
        () => "resolved",
        () => "rejected",
      );
      await vi.advanceTimersByTimeAsync(CHANNEL_REQUEST_TIMEOUT_MS + 1);
      expect(await settled).toBe("rejected");
    });
    it("a late reply to a timed-out request is dropped, not a protocol break (the dispatcher is the trusted side)", async () => {
      const { ch, sent, reply, failedCalls } = harness();
      const p = ch.deps(HANDSHAKE).readWebAccess();
      p.catch(() => {});
      const id = lastId(sent);
      await vi.advanceTimersByTimeAsync(CHANNEL_REQUEST_TIMEOUT_MS + 1);
      await expect(p).rejects.toThrow(/timed out/);
      reply({ v, type: "readWebAccess.res", id, on: true });
      expect(ch.failed).toBe(false);
      expect(failedCalls()).toBe(0);
      // A later request still works.
      const q = ch.deps(HANDSHAKE).readWebAccess();
      reply({ v, type: "readWebAccess.res", id: lastId(sent), on: false });
      expect(await q).toBe(false);
      // A reply to an id that was never issued is still a break.
      reply({ v, type: "readWebAccess.res", id: 9_999, on: true });
      expect(ch.failed).toBe(true);
    });
    it("timed-out ids are remembered boundedly: past 256 the oldest is forgotten, so its late reply is a break", async () => {
      const { ch, sent, reply, failedCalls } = harness();
      const deps = ch.deps(HANDSHAKE);
      const ids: number[] = [];
      for (let i = 0; i < 257; i++) {
        deps.readWebAccess().catch(() => {});
        ids.push(lastId(sent));
      }
      await vi.advanceTimersByTimeAsync(CHANNEL_REQUEST_TIMEOUT_MS + 1);
      // The second-oldest is still remembered: dropped.
      reply({ v, type: "readWebAccess.res", id: ids[1], on: true });
      expect(ch.failed).toBe(false);
      // The oldest fell out of the 256-entry memory: a reply to no pending or remembered request.
      reply({ v, type: "readWebAccess.res", id: ids[0], on: true });
      expect(ch.failed).toBe(true);
      expect(failedCalls()).toBe(1);
    });
    // CTO 2026-12-11 (AC-B4): the channel timeout is only the backstop; every core deadline answers first.
    it("CHANNEL_REQUEST_TIMEOUT_MS is larger than every core vend deadline", () => {
      for (const ms of [VEND_FLAG_READ_DEADLINE_MS, VEND_WEB_READ_DEADLINE_MS, VEND_LIST_DEADLINE_MS, VEND_CONSUME_DEADLINE_MS, VEND_CREATE_DEADLINE_MS]) {
        expect(CHANNEL_REQUEST_TIMEOUT_MS).toBeGreaterThan(ms);
      }
    });
  });
});

describe("the real core over the channel (AC-L13b: every core dependency is a channel request)", () => {
  it("a flag-off answer from the dispatcher makes the interceptor refuse flag-off, audited over the channel", async () => {
    const { ch, sent, reply } = harness();
    reply(HANDSHAKE);
    const interceptor = createInterceptor(ch.deps(await ch.handshake), HANDSHAKE.session, IRON_PROXY_CAPABILITIES);
    const verdict = interceptor.decide({
      method: "POST",
      host: "api.github.com",
      connectTarget: "api.github.com:443",
      sni: "api.github.com",
      requestTarget: "/repos/acme/widgets/issues",
      headers: [
        ["Host", "api.github.com"],
        ["User-Agent", "gh"],
      ],
      body: async () => ({ bytes: new TextEncoder().encode("{}"), complete: true }),
    });
    await vi.waitFor(() => expect(sent.some((m) => m.type === "readFlag")).toBe(true));
    const flagReq = sent.find((m) => m.type === "readFlag") as { id: number };
    reply({ v, type: "readFlag.res", id: flagReq.id, flag: { on: false, subreason: "off" } });
    const out = await verdict;
    expect(out.outcome).toBe("deny");
    expect(sent.some((m) => m.type === "audit.refused")).toBe(true);
  });
  // CTO fix-round R9: the create outcome's subreason crosses only as a member of the closed enum. A reply carrying any other
  // label is a protocol break: the channel closes, and the core refuses this request with no create outcome to read.
  it("a createVend reply whose subreason is not a member breaks the channel; the request is refused without it", async () => {
    const { ch, sent, reply, failedCalls } = harness();
    reply(HANDSHAKE);
    const interceptor = createInterceptor(ch.deps(await ch.handshake), HANDSHAKE.session, IRON_PROXY_CAPABILITIES);
    const verdict = interceptor.decide({
      method: "POST",
      host: "api.github.com",
      connectTarget: "api.github.com:443",
      sni: "api.github.com",
      requestTarget: "/repos/acme/widgets/pulls",
      headers: [
        ["Host", "api.github.com"],
        ["User-Agent", "gh"],
        ["Content-Type", "application/json"],
      ],
      body: async () => ({ bytes: new TextEncoder().encode('{"title":"t","head":"feature","base":"main"}'), complete: true }),
    });
    const answered = new Set<number>();
    let settled = false;
    void verdict.finally(() => (settled = true));
    await vi.waitFor(
      () => {
        for (const m of sent) {
          if (!("id" in m) || m.type === "probe.ok" || answered.has(m.id)) continue;
          answered.add(m.id);
          if (m.type === "readFlag") reply({ v, type: "readFlag.res", id: m.id, flag: { on: true } });
          else if (m.type === "readWebAccess") reply({ v, type: "readWebAccess.res", id: m.id, on: true });
          else if (m.type === "listLive") reply({ v, type: "listLive.res", id: m.id, rows: [] });
          else if (m.type === "createVend")
            reply({ v, type: "createVend.res", id: m.id, outcome: { ok: false, reason: "approval-unavailable", subreason: "not-a-subreason" } as never });
        }
        expect(settled).toBe(true);
      },
      { timeout: 3000 },
    );
    expect(sent.some((m) => m.type === "createVend")).toBe(true);
    expect(ch.failed).toBe(true);
    expect(failedCalls()).toBe(1);
    const out = await verdict;
    expect(out).toMatchObject({ outcome: "deny", reason: "approval-unavailable", subreason: "rpc_error" });
    expect(JSON.stringify(sent)).not.toContain("not-a-subreason");
  });
});
