/**
 * The egress chain's channel protocol (#11637 PR-3b2; CTO G13, R7, R16, Q3; CLO memo section 15 item 8, L20): the closed,
 * versioned, typed message set between the dispatcher (`server/egress-chain.ts`) and the per-session hook process
 * (the adapter entry `HOOK_ENTRY` in `scripts/build-egress-bundles.mjs`). Neither core nor adapter owns it (R7): it imports only zod and types from
 * the core's contract seam, so it adds no core or transport module to either side's closure.
 *
 * Wire: newline-delimited JSON over the hook's fd 3 (`stdio[3] = "pipe"` at spawn, `new net.Socket({ fd: 3 })` in the
 * hook). One frame is one message, at most `MAX_FRAME_BYTES` bytes before its newline. Every message is a strict object
 * with `v: 1` and a `type` from a closed list; an unknown type, an extra field, a schema miss, a frame over the cap or a
 * line that is not JSON is a `ChannelProtocolError`, and the reader closes the channel (the dispatcher then marks the chain
 * dead; the hook refuses everything and waits to be killed).
 *
 * Hook -> dispatcher (memo item 8):
 * - requests, each with an `id` the reply echoes: `readFlag`, `readWebAccess`, `listLive`, `consume` and `createVend`. The
 *   dispatcher fills workspace, conversation and requester from its own binding (B-7): no request carries them.
 *   `createVend` carries only `{kind, host, fields, bodyBytes}` (F78); the dispatcher hashes.
 * - one-way notices: `audit.vended`, `audit.refused` (B-4 keys only, re-validated by `safeVendFields` on the dispatcher
 *   side before it emits) and `fault` (an `op` from `HOOK_FAULT_OPS`, never error text).
 * - `probe.ok`: the answer to the watchdog probe.
 *
 * Dispatcher -> hook: the one `handshake` (the session binding, the repository allowlist and stand-in it carries, the
 * action-hash subkey and the router-credential verifier: memo items 2, 8 and 11, CLO L20), the watchdog `probe`, and one
 * reply per request (`<op>.res`, or `error.res` when the dispatcher-side call threw; `code` is an error class, never text).
 */
import { createHash } from "node:crypto";

import { z } from "zod/v4";

import type { InterceptDeps, InterceptSession } from "@/server/credential-broker/intercept-contract";

export const CHANNEL_PROTOCOL_VERSION = 1 as const;

/** One frame's cap, newline excluded. Over it the channel closes (a vend's `fields` and a live-row list are far smaller). */
export const MAX_FRAME_BYTES = 256 * 1024;

/**
 * The hook's fault notice operations (memo item 4: a closed set fixed in code). `handler-catch`: the adapter's catch (F103).
 * `uncaught`: an uncaught exception or rejection, sent best effort before exit (R16). `reply-guard`: `main.ts`'s serializer
 * guard replaced an action other than CONTINUE or REJECT (CTO Q1). `header-strip-empty`: a strip left no header value (CTO
 * Q2). `connect-refused`: the CONNECT gate refused a tunnel (CTO Q3). `injector-spawn` / `injector-exit`: the injector did
 * not start, or exited. `server-bind`: the gRPC server could not bind its socket. `channel`: a channel request failed on the hook side.
 */
export const HOOK_FAULT_OPS = Object.freeze([
  "handler-catch",
  "uncaught",
  "reply-guard",
  "header-strip-empty",
  "connect-refused",
  "injector-spawn",
  "injector-exit",
  "server-bind",
  "channel",
] as const);
export type HookFaultOp = (typeof HOOK_FAULT_OPS)[number];

/** The B-4 keys an audit notice may carry: `VEND_AUDIT_KEYS` (pinned equal by protocol.test.ts; spelled here so no core module joins the adapter's closure). */
export const CHANNEL_AUDIT_KEYS = Object.freeze([
  "session",
  "request_id",
  "source",
  "host",
  "method",
  "class",
  "reason",
  "subreason",
  "outcome",
  "approval_id",
  "action_sha256",
] as const);

// ---------------------------------------------------------------------------------------------------------------------------
// Shapes
// ---------------------------------------------------------------------------------------------------------------------------

const v = z.literal(CHANNEL_PROTOCOL_VERSION);
const reqId = z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER);
const shortStr = z.string().max(512);
const uuid = z.string().regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i);

const auditFields = z.strictObject(Object.fromEntries(CHANNEL_AUDIT_KEYS.map((k) => [k, shortStr.optional()])) as Record<(typeof CHANNEL_AUDIT_KEYS)[number], z.ZodOptional<z.ZodString>>);

/** The approval statuses (`APPROVAL_STATUSES`, pinned equal by protocol.test.ts). */
export const CHANNEL_APPROVAL_STATUSES = Object.freeze(["pending", "approved", "rejected", "expired", "consumed"] as const);
/** The flag subreasons (`VEND_FLAG_SUBREASONS`, pinned equal by protocol.test.ts). */
export const CHANNEL_FLAG_SUBREASONS = Object.freeze(["off", "read-failed", "fell-back", "no-workspace"] as const);

/**
 * A live approval as the hook needs it: exactly the row fields `decideVend` reads (data minimization: no canonical action,
 * no timestamps, no decider), plus the request count. The dispatcher projects with `projectLiveApproval`.
 */
const liveRow = z.strictObject({
  approval: z.strictObject({
    id: z.string().max(64),
    workspace_id: z.string().max(64),
    conversation_id: z.string().max(64),
    requested_by_user_id: z.string().max(64).nullable(),
    tool_name: z.string().max(128),
    action_sha256: z.string().max(128),
    status: z.enum(CHANNEL_APPROVAL_STATUSES),
  }),
  requestCount: z.number().int().nonnegative(),
});
export type ChannelLiveApproval = z.infer<typeof liveRow>;

const brokerFlag = z.union([z.strictObject({ on: z.literal(true) }), z.strictObject({ on: z.literal(false), subreason: z.enum(CHANNEL_FLAG_SUBREASONS) })]);

const consumeResult = z.union([
  z.strictObject({ consumed: z.literal(true) }),
  z.strictObject({ consumed: z.literal(false), reason: shortStr, code: shortStr.optional() }),
]);

const createOutcome = z.union([
  z.strictObject({
    ok: z.literal(true),
    approvalId: z.string().max(64),
    created: z.boolean(),
    notify: z.boolean(),
    expiresAt: shortStr,
    requestCount: z.number().int().nonnegative(),
    afterUsedApproval: z.boolean(),
    status: z.enum(CHANNEL_APPROVAL_STATUSES),
  }),
  z.strictObject({
    ok: z.literal(false),
    reason: z.enum(["binding-invalid", "invalid-action", "body-too-large", "approval-unavailable"]),
    subreason: shortStr.optional(),
  }),
  z.strictObject({ ok: z.literal(false), reason: z.literal("denied-recently"), liftsAt: shortStr.optional() }),
  z.strictObject({ ok: z.literal(false), reason: z.literal("cap"), capScope: z.enum(["conversation", "workspace"]) }),
]);

const session = z.strictObject({
  binding: z.strictObject({ sessionId: uuid, workspaceId: uuid, conversationId: uuid, requesterUserId: uuid }),
  repositories: z.array(z.string().min(3).max(141)).max(64),
  credentialStandIn: z.string().min(1).max(256).optional(),
});

/** Hook -> dispatcher. */
export const HookMessageSchema = z.discriminatedUnion("type", [
  z.strictObject({ v, type: z.literal("readFlag"), id: reqId }),
  z.strictObject({ v, type: z.literal("readWebAccess"), id: reqId }),
  z.strictObject({ v, type: z.literal("listLive"), id: reqId }),
  z.strictObject({ v, type: z.literal("consume"), id: reqId, approvalId: z.string().max(64), hash: z.string().max(128) }),
  z.strictObject({
    v,
    type: z.literal("createVend"),
    id: reqId,
    request: z.strictObject({ kind: z.string().max(32), host: z.string().max(253), fields: z.unknown(), bodyBytes: z.number().int().nonnegative().optional() }),
  }),
  z.strictObject({ v, type: z.literal("audit.vended"), fields: auditFields }),
  z.strictObject({ v, type: z.literal("audit.refused"), fields: auditFields.extend({ reason: shortStr }) }),
  z.strictObject({ v, type: z.literal("fault"), op: z.enum(HOOK_FAULT_OPS) }),
  z.strictObject({ v, type: z.literal("probe.ok"), id: reqId }),
]);
export type HookMessage = z.infer<typeof HookMessageSchema>;

/** Dispatcher -> hook. */
export const DispatcherMessageSchema = z.discriminatedUnion("type", [
  z.strictObject({
    v,
    type: z.literal("handshake"),
    session,
    /** The 32-byte action-hash subkey (F76), base64. */
    subkey: z.string().regex(/^[A-Za-z0-9+/]{43}=$/),
    /** sha256 hex of the exact `Proxy-Authorization` value the forwarder sends (CTO Q3, CLO L20). */
    routerVerifier: z.string().regex(/^[0-9a-f]{64}$/),
  }),
  z.strictObject({ v, type: z.literal("probe"), id: reqId }),
  z.strictObject({ v, type: z.literal("readFlag.res"), id: reqId, flag: brokerFlag }),
  z.strictObject({ v, type: z.literal("readWebAccess.res"), id: reqId, on: z.boolean() }),
  z.strictObject({ v, type: z.literal("listLive.res"), id: reqId, rows: z.array(liveRow).max(256) }),
  z.strictObject({ v, type: z.literal("consume.res"), id: reqId, result: consumeResult }),
  z.strictObject({ v, type: z.literal("createVend.res"), id: reqId, outcome: createOutcome }),
  z.strictObject({ v, type: z.literal("error.res"), id: reqId, code: shortStr.optional() }),
]);
export type DispatcherMessage = z.infer<typeof DispatcherMessageSchema>;

export type ChannelHandshake = Extract<DispatcherMessage, { type: "handshake" }>;
export type ChannelSession = ChannelHandshake["session"];

// Compile-time: what crosses is what the core's deps return (one direction: a channel value is a dep value).
type DepResult<K extends keyof InterceptDeps> = InterceptDeps[K] extends (...a: never[]) => Promise<infer R> ? R : never;
const _flag: (x: z.infer<typeof brokerFlag>) => DepResult<"readFlag"> = (x) => x;
const _consume: (x: z.infer<typeof consumeResult>) => DepResult<"consume"> = (x) => x;
const _session: (x: ChannelSession) => InterceptSession = (x) => x;
void _flag;
void _consume;
void _session;

/** The dispatcher's projection of a live approval onto what crosses (the fields `decideVend` reads). */
export function projectLiveApproval(l: DepResult<"listLive">[number]): ChannelLiveApproval {
  const a = l.approval;
  return {
    approval: {
      id: a.id,
      workspace_id: a.workspace_id,
      conversation_id: a.conversation_id,
      requested_by_user_id: a.requested_by_user_id,
      tool_name: a.tool_name,
      action_sha256: a.action_sha256,
      status: a.status,
    },
    requestCount: l.requestCount,
  };
}

// ---------------------------------------------------------------------------------------------------------------------------
// Frames
// ---------------------------------------------------------------------------------------------------------------------------

export type ChannelProtocolFailure = "frame-too-large" | "not-json" | "schema";

export class ChannelProtocolError extends Error {
  constructor(public readonly failure: ChannelProtocolFailure) {
    super(`egress chain channel: ${failure}`);
    this.name = "ChannelProtocolError";
  }
}

/** One message as one frame. Throws `ChannelProtocolError("frame-too-large")` over the cap: a sender never writes one. */
export function encodeFrame(msg: HookMessage | DispatcherMessage): string {
  const line = JSON.stringify(msg);
  if (Buffer.byteLength(line, "utf8") > MAX_FRAME_BYTES) throw new ChannelProtocolError("frame-too-large");
  return `${line}\n`;
}

/**
 * Splits a byte stream into frames and validates each against `schema`. `push` returns the messages completed by a chunk,
 * or throws `ChannelProtocolError` on the first bad frame (an over-cap partial line included, so a sender that never sends
 * a newline cannot grow the buffer). After a throw the decoder stays failed: the reader closes the channel.
 */
export class FrameDecoder<T> {
  private buf = "";
  private failed: ChannelProtocolError | null = null;
  constructor(private readonly schema: z.ZodType<T>) {}

  push(chunk: Buffer | string): T[] {
    if (this.failed) throw this.failed;
    this.buf += typeof chunk === "string" ? chunk : chunk.toString("utf8");
    const out: T[] = [];
    let nl: number;
    while ((nl = this.buf.indexOf("\n")) !== -1) {
      const line = this.buf.slice(0, nl);
      this.buf = this.buf.slice(nl + 1);
      out.push(this.decodeLine(line));
    }
    if (Buffer.byteLength(this.buf, "utf8") > MAX_FRAME_BYTES) this.fail("frame-too-large");
    return out;
  }

  private decodeLine(line: string): T {
    if (Buffer.byteLength(line, "utf8") > MAX_FRAME_BYTES) this.fail("frame-too-large");
    let raw: unknown;
    try {
      raw = JSON.parse(line);
    } catch {
      return this.fail("not-json");
    }
    const parsed = this.schema.safeParse(raw);
    if (!parsed.success) return this.fail("schema");
    return parsed.data;
  }

  private fail(failure: ChannelProtocolFailure): never {
    this.failed = new ChannelProtocolError(failure);
    throw this.failed;
  }
}

// ---------------------------------------------------------------------------------------------------------------------------
// The hook's launch contract: its one argv flag and the files the dispatcher writes in the chain directory (no secret is
// ever in argv or env; AC-L3). The handshake is the only message that carries session data.
// ---------------------------------------------------------------------------------------------------------------------------

/** `node egress-hook.mjs --chain-dir <absolute dir>`: the hook's whole argv after the script. */
export const HOOK_CHAIN_DIR_FLAG = "--chain-dir";

/** File names inside the chain directory (mode 0600, the directory 0700, on tmpfs; R9). */
export const CHAIN_FILES = Object.freeze({
  /** The hook's gRPC listen socket (`unix:<dir>/hook.sock`); the injector's `grpc` transform targets it. */
  hookSocket: "hook.sock",
  /** The hook's mTLS server certificate chain and key (memo item 2 (b)). */
  hookServerCert: "hook-server.crt",
  hookServerKey: "hook-server.key",
  /** The per-session root that signed the injector's hook-client certificate: the only client the hook accepts. */
  hookClientRoot: "hook-client-root.crt",
  /** The rendered injector config (`-config`). */
  injectorConfig: "injector.yaml",
} as const);

// ---------------------------------------------------------------------------------------------------------------------------
// The router-credential verifier (CTO Q3, CLO L20): one function on both sides of the cross-phase contract.
// ---------------------------------------------------------------------------------------------------------------------------

/**
 * The exact `Proxy-Authorization` header VALUE the forwarder sends to `tunnel_listen` for a router-only credential (CTO
 * 2026-12-11 Phase 4 fork B): `Basic base64("router:" + credential)`. `infra/egress-forwarder.mjs` builds the same bytes
 * (it is plain node and cannot import this); `test/egress-forwarder-inject-route.test.ts` pins the two together through the
 * hook's own `admitsConnect`. The dispatcher's handshake carries `routerCredentialVerifier(routerProxyAuthorizationValue(c))`.
 */
export function routerProxyAuthorizationValue(routerCredential: string): string {
  return `Basic ${Buffer.from(`router:${routerCredential}`, "utf8").toString("base64")}`;
}

/** sha256 hex of the exact `Proxy-Authorization` header VALUE the forwarder sends (scheme included, as sent). */
export function routerCredentialVerifier(proxyAuthorizationValue: string): string {
  return createHash("sha256").update(proxyAuthorizationValue, "utf8").digest("hex");
}
