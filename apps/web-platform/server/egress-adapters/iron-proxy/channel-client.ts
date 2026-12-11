/**
 * The hook's end of the egress chain channel (#11637 PR-3b2; CTO G13, R7; memo section 15 items 2 and 8). Every core
 * dependency is a channel request to the dispatcher (AC-L13b): the flag and web-access re-reads, the live-approval list, the
 * consume and the vend create. The audits and fault notices are one-way. `randomId` and `actionHashKey` stay in the hook (the
 * subkey arrives in the handshake). The hook holds no Sentry, no service-role key, no Flagsmith key and no token.
 *
 * Fail closed: any frame that fails `protocol.ts`'s schema, a second handshake, a reply to no pending request or of the wrong
 * type, or a closed channel makes the channel `failed`: every pending and later request rejects, and `onFailed` runs once (the
 * hook then refuses every request). A request with no reply within `CHANNEL_REQUEST_TIMEOUT_MS` rejects.
 */
import { randomUUID } from "node:crypto";

import { ApprovalServiceError, type InterceptDeps } from "@/server/credential-broker/intercept";
import {
  CHANNEL_AUDIT_KEYS,
  CHANNEL_PROTOCOL_VERSION,
  DispatcherMessageSchema,
  encodeFrame,
  FrameDecoder,
  type ChannelHandshake,
  type DispatcherMessage,
  type HookFaultOp,
  type HookMessage,
} from "@/server/egress-chain/protocol";

/** A request the dispatcher has not answered in this long rejects: the outer backstop. The core's own deadlines are shorter for
 * every op (the flag and web-access re-reads 5 s, list, consume and create 3 s; vend-limits.ts, CTO 2026-12-11). */
export const CHANNEL_REQUEST_TIMEOUT_MS = 30_000;

type Op = "readFlag" | "readWebAccess" | "listLive" | "consume" | "createVend";
type Reply = Exclude<DispatcherMessage, { type: "handshake" | "probe" }>;

interface Pending {
  op: Op;
  resolve(m: Reply): void;
  reject(e: Error): void;
  timer: ReturnType<typeof setTimeout>;
}

export interface HookChannel {
  /** Feed bytes read from fd 3. */
  receive(chunk: Buffer | string): void;
  /** The channel closed or errored: fail. */
  close(): void;
  /** Resolves with the one handshake; rejects if the channel fails first. */
  readonly handshake: Promise<ChannelHandshake>;
  /** The core's deps over the channel, bound to the handshake's subkey. */
  deps(handshake: ChannelHandshake): InterceptDeps;
  /** A one-way fault notice (best effort). */
  fault(op: HookFaultOp): void;
  readonly failed: boolean;
}

export interface HookChannelIo {
  write(frame: string): void;
  onFailed(): void;
  setTimeout?: typeof setTimeout;
  clearTimeout?: typeof clearTimeout;
}

/** The audit fields as the dispatcher's schema takes them: B-4 keys only, string values of at most 512 characters. */
function auditFields(fields: unknown): Record<string, string> {
  const out: Record<string, string> = {};
  if (typeof fields !== "object" || fields === null) return out;
  for (const key of CHANNEL_AUDIT_KEYS) {
    const value = (fields as Record<string, unknown>)[key];
    if (typeof value === "string" && value.length <= 512) out[key] = value;
  }
  return out;
}

export function createHookChannel(io: HookChannelIo): HookChannel {
  const decoder = new FrameDecoder(DispatcherMessageSchema);
  const pending = new Map<number, Pending>();
  const setT = io.setTimeout ?? setTimeout;
  const clearT = io.clearTimeout ?? clearTimeout;
  let nextId = 1;
  let failed = false;
  let handshakeSeen = false;
  let resolveHandshake!: (h: ChannelHandshake) => void;
  let rejectHandshake!: (e: Error) => void;
  const handshake = new Promise<ChannelHandshake>((res, rej) => {
    resolveHandshake = res;
    rejectHandshake = rej;
  });
  // A failed channel before the handshake must not surface as an unhandled rejection; callers still see it.
  handshake.catch(() => {});

  const send = (msg: HookMessage): void => {
    if (failed) return;
    try {
      io.write(encodeFrame(msg));
    } catch {
      fail();
    }
  };

  function fail(): void {
    if (failed) return;
    failed = true;
    const err = new Error("egress chain channel failed");
    rejectHandshake(err);
    for (const [, p] of pending) {
      clearT(p.timer);
      p.reject(err);
    }
    pending.clear();
    try {
      io.onFailed();
    } catch {
      // The hook is already refusing everything.
    }
  }

  function onMessage(m: DispatcherMessage): void {
    if (m.type === "handshake") {
      if (handshakeSeen) return fail();
      handshakeSeen = true;
      return resolveHandshake(m);
    }
    if (m.type === "probe") return send({ v: CHANNEL_PROTOCOL_VERSION, type: "probe.ok", id: m.id });
    const p = pending.get(m.id);
    if (!p || (m.type !== "error.res" && m.type !== `${p.op}.res`)) return fail();
    pending.delete(m.id);
    clearT(p.timer);
    p.resolve(m);
  }

  function request(op: Op, extra: Record<string, unknown> = {}): Promise<Reply> {
    if (failed) return Promise.reject(new Error("egress chain channel failed"));
    const id = nextId++;
    return new Promise<Reply>((resolve, reject) => {
      const timer = setT(() => {
        pending.delete(id);
        reject(new Error("egress chain channel request timed out"));
      }, CHANNEL_REQUEST_TIMEOUT_MS);
      pending.set(id, { op, resolve, reject, timer });
      send({ v: CHANNEL_PROTOCOL_VERSION, type: op, id, ...extra } as HookMessage);
    });
  }

  const expect = <T extends Reply["type"]>(m: Reply, type: T): Extract<Reply, { type: T }> => {
    if (m.type !== type) throw m.type === "error.res" ? new Error("egress chain dispatcher call failed") : new Error("egress chain reply type");
    return m as Extract<Reply, { type: T }>;
  };

  return {
    receive(chunk) {
      if (failed) return;
      let msgs: DispatcherMessage[];
      try {
        msgs = decoder.push(chunk);
      } catch {
        return fail();
      }
      for (const m of msgs) {
        if (failed) return;
        onMessage(m);
      }
    },
    close: fail,
    handshake,
    get failed() {
      return failed;
    },
    fault(op) {
      send({ v: CHANNEL_PROTOCOL_VERSION, type: "fault", op });
    },
    deps(h) {
      const subkey = Buffer.from(h.subkey, "base64");
      return {
        // The dispatcher reads the flag for ITS binding's workspace (B-7): the argument is not sent.
        async readFlag() {
          return expect(await request("readFlag"), "readFlag.res").flag;
        },
        async readWebAccess() {
          return expect(await request("readWebAccess"), "readWebAccess.res").on;
        },
        // The dispatcher lists for ITS binding's conversation (B-7). A dispatcher-side failure keeps its code (list-failed:<code>);
        // the `fn` label names the channel op, not the RPC: this process reads no approval table (it relays the dispatcher's rows).
        async listLive() {
          const m = await request("listLive");
          if (m.type === "error.res") throw new ApprovalServiceError("hook-channel:listLive", m.code);
          return expect(m, "listLive.res").rows.map((r) => ({
            // Only the fields decideVend reads cross the channel; the rest of the row is absent by design (data minimization).
            approval: { ...r.approval } as unknown as Awaited<ReturnType<InterceptDeps["listLive"]>>[number]["approval"],
            requestCount: r.requestCount,
          }));
        },
        async consume(p) {
          return expect(await request("consume", { approvalId: p.id, hash: p.hash }), "consume.res").result;
        },
        async createVend(p) {
          const request_ = { kind: p.kind, host: p.host, fields: p.fields, ...(p.bodyBytes === undefined ? {} : { bodyBytes: p.bodyBytes }) };
          const outcome = expect(await request("createVend", { request: request_ }), "createVend.res").outcome;
          // The dispatcher is the side that filters subreasons (`vendSubreason`) before it answers.
          return outcome as Awaited<ReturnType<InterceptDeps["createVend"]>>;
        },
        audit: {
          vended(fields) {
            send({ v: CHANNEL_PROTOCOL_VERSION, type: "audit.vended", fields: auditFields(fields) });
          },
          refused(fields) {
            send({ v: CHANNEL_PROTOCOL_VERSION, type: "audit.refused", fields: { ...auditFields(fields), reason: String(fields.reason).slice(0, 512) } });
          },
        },
        randomId: () => randomUUID(),
        actionHashKey: () => Buffer.from(subkey),
      };
    },
  };
}
