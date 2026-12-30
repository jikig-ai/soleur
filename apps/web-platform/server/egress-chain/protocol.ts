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
 * Dispatcher -> hook: the one `handshake` (the session binding, the repository allowlist, default branch and stand-in it carries, the
 * action-hash subkey and the router-credential verifier: memo items 2, 8 and 11, CLO L20), the watchdog `probe`, and one
 * reply per request (`<op>.res`, or `error.res` when the dispatcher-side call threw; `code` is an error class, never text).
 */
import { createHash } from "node:crypto";

import { z } from "zod/v4";

import type { InterceptDeps, InterceptSession } from "@/server/credential-broker/intercept-contract";

export const CHANNEL_PROTOCOL_VERSION = 1 as const;

/** A hook request the dispatcher has not answered in this long rejects on the hook side: the outer backstop. */
export const CHANNEL_REQUEST_TIMEOUT_MS = 30_000;
/**
 * The dispatcher bounds each channel dep call by this, and answers `error.res` when it passes, so a reply never arrives after
 * the hook's `CHANNEL_REQUEST_TIMEOUT_MS` (the hook also drops a late reply to an id it timed out).
 */
export const CHANNEL_DEP_DEADLINE_MS = 25_000;

/** One frame's cap, newline excluded. Over it the channel closes (a live-row list is far smaller; a REST write's `fields` stay under it because the body is capped, `VEND_REST_BODY_CAP_BYTES`). */
export const MAX_FRAME_BYTES = 256 * 1024;

/**
 * The hook's fault notice operations (memo item 4: a closed set fixed in code). `handler-catch`: the adapter's catch (F103).
 * `uncaught`: an uncaught exception or rejection, sent best effort before exit (R16). `reply-guard`: `hook-service.ts`'s reply
 * guard replaced an action other than CONTINUE or REJECT (CTO Q1), or a CONTINUE that would send on the injector's own copy of
 * the request (PR-3e); or the adapter got a verdict that it cannot carry out. `header-strip-empty`: a strip left no header value (CTO
 * Q2). `connect-refused`: the CONNECT gate refused a tunnel (CTO Q3). `injector-spawn` / `injector-exit`: the injector did
 * not start, or exited (`injector-exit` alone may carry the exit's `code` and `signal`, closed sets). `server-bind`: the gRPC
 * server could not bind its socket.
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
 * Every vend subreason (`VEND_SUBREASONS`, pinned equal by protocol.test.ts; spelled here from the same component lists so no
 * core module joins either closure). A create outcome's `subreason` crosses only as a member: never free text.
 */
const RPC_CODES = ["57014", "57P01", "57P03", "08006", "42501", "42883", "40001", "40P01", "53300", "55P03", "PGRST000", "PGRST001", "PGRST002", "PGRST003", "PGRST202", "PGRST301", "PGRST303", "bad_payload"] as const;
// Literal-typed and checked against the core's type (`satisfies`): a member the core does not have is a compile error here, and
// `_create` below fails to compile when the core gains one this list lacks (no cast; review of PR-3b2, T2). The `receive-pack`
// label is a census row (census-git-push-sites, CTO fix-round R9): a body-defect name, never a git invocation.
export const CHANNEL_SUBREASONS = Object.freeze([
  ...CHANNEL_FLAG_SUBREASONS,
  ...(["not_found", "hash_mismatch", "wrong_conversation", "expired", "decider_not_owner", "requester_not_member", "not_approved", "already_consumed", "rpc_error", "bad_request", "unknown"] as const),
  ...(["key-unavailable", "method-mismatch", "list-failed", "list-timeout", "consume-timeout", "create-timeout", "requester-mismatch", "bad_payload", "create-mismatch"] as const),
  ...(["22023", "42501", "P0001"] as const).map((c) => `create-refused:${c}` as const),
  ...(["host-mismatch", "host-spelling", "method-override", "content-type", "encoding", "outside-allowlist", "flag-off", "web-off", "placeholder-position", "framing", "request-target"] as const),
  ...(["web-read-failed", "body-shape", "pending-no-id", "create-outcome", "exception", "hash-divergence", "stand-in", "too-many-updates", "push-option", "receive-pack", "no-repository", "body-over-card-cap", "body-not-showable"] as const),
  ...(["default-branch", "ref-outside-heads", "delete", "default-branch-unknown"] as const),
  ...(["graphql-write", "graphql-search", "graphql-repository", "graphql-projects", "graphql-field", "graphql-form"] as const),
  ...RPC_CODES.flatMap((c) => [`list-failed:${c}` as const, `rpc_error:${c}` as const]),
] as const satisfies readonly CreateSubreason[]);

/** The signal names an injector exit may report (Linux `os.constants.signals`; pinned by protocol.test.ts). A closed set, never text. */
export const CHANNEL_EXIT_SIGNALS = Object.freeze([
  "SIGHUP", "SIGINT", "SIGQUIT", "SIGILL", "SIGTRAP", "SIGABRT", "SIGIOT", "SIGBUS", "SIGFPE", "SIGKILL", "SIGUSR1", "SIGSEGV",
  "SIGUSR2", "SIGPIPE", "SIGALRM", "SIGTERM", "SIGCHLD", "SIGSTKFLT", "SIGCONT", "SIGSTOP", "SIGTSTP", "SIGTTIN", "SIGTTOU",
  "SIGURG", "SIGXCPU", "SIGXFSZ", "SIGVTALRM", "SIGPROF", "SIGWINCH", "SIGIO", "SIGPOLL", "SIGPWR", "SIGSYS",
] as const);
export type ChannelExitSignal = (typeof CHANNEL_EXIT_SIGNALS)[number];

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

type CreateSubreason = NonNullable<Extract<DepResult<"createVend">, { subreason?: unknown }>["subreason"]>;
const createSubreason = z.enum(CHANNEL_SUBREASONS);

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
    subreason: createSubreason.optional(),
  }),
  z.strictObject({ ok: z.literal(false), reason: z.literal("denied-recently"), liftsAt: shortStr.optional() }),
  z.strictObject({ ok: z.literal(false), reason: z.literal("cap"), capScope: z.enum(["conversation", "workspace"]) }),
]);

/**
 * The handshake's session. It is the one check of the stand-in and the repository ids, and limits the default branch's name (PR-3e, CTO N7, N8): `spawnEgressChain`
 * parses the session with it before it renders the injector's config from the same values, and the hook parses it on arrival.
 */
export const ChannelSessionSchema = z.strictObject({
  binding: z.strictObject({ sessionId: uuid, workspaceId: uuid, conversationId: uuid, requesterUserId: uuid }),
  repositories: z.array(z.string().min(3).max(141)).max(64),
  repositoryIds: z
    .array(z.number().int().positive().max(Number.MAX_SAFE_INTEGER))
    .min(1)
    .max(64)
    .refine((ids) => new Set(ids).size === ids.length),
  // #14893: as GitHub spells it, or null when it could not be read or used, which refuses every push.
  // `withDefaultBranch`, the only source, is stricter: it also makes a name that starts with `refs/` null.
  defaultBranch: z.string().max(255).regex(/^[!-~\u0080-\uffff]+$/).nullable(),
  // Printable ASCII, no space: the core's byte scan can find it, and the injector's substitution is a plain text match.
  credentialStandIn: z.string().max(256).regex(/^[\x21-\x7e]+$/),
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
  z
    .strictObject({
      v,
      type: z.literal("fault"),
      op: z.enum(HOOK_FAULT_OPS),
      /** `injector-exit` only: the exit code (0-255) or null. */
      code: z.number().int().min(0).max(255).nullable().optional(),
      /** `injector-exit` only: the signal name from `CHANNEL_EXIT_SIGNALS`, or null. */
      signal: z.enum(CHANNEL_EXIT_SIGNALS).nullable().optional(),
    })
    .refine((m) => m.op === "injector-exit" || (m.code === undefined && m.signal === undefined)),
  z.strictObject({ v, type: z.literal("probe.ok"), id: reqId }),
]);
export type HookMessage = z.infer<typeof HookMessageSchema>;

/**
 * The hook's requests: the messages that carry an id the reply echoes (`probe.ok` answers the dispatcher's probe instead). One
 * list for both ends: the dispatcher's `answer()` and the hook's channel client derive their request types from it.
 */
export const HOOK_REQUEST_TYPES = Object.freeze(["readFlag", "readWebAccess", "listLive", "consume", "createVend"] as const);
export type HookRequestType = (typeof HOOK_REQUEST_TYPES)[number];
// Compile-time: every request type is a hook message type.
const _requestTypes: (t: HookRequestType) => HookMessage["type"] = (t) => t;
void _requestTypes;

/** Dispatcher -> hook. */
export const DispatcherMessageSchema = z.discriminatedUnion("type", [
  z.strictObject({
    v,
    type: z.literal("handshake"),
    session: ChannelSessionSchema,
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
// Both directions for the create outcome: the dispatcher sends a dep value, and the hook hands the decoded one to the core.
const _create: (x: DepResult<"createVend">) => z.infer<typeof createOutcome> = (x) => x;
const _createBack: (x: z.infer<typeof createOutcome>) => DepResult<"createVend"> = (x) => x;
// A live row's status as the core reads it (the hook relays the decoded row to `decideVend`).
const _list: (x: ChannelLiveApproval["approval"]["status"]) => DepResult<"listLive">[number]["approval"]["status"] = (x) => x;
void _flag;
void _consume;
void _session;
void _create;
void _createBack;
void _list;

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
  /** Raw bytes, split at 0x0a before any decoding: a newline byte never occurs inside a UTF-8 multi-byte sequence, so a chunk
   * boundary inside a character cannot corrupt it. */
  private buf: Buffer = Buffer.alloc(0);
  private failed: ChannelProtocolError | null = null;
  constructor(private readonly schema: z.ZodType<T>) {}

  push(chunk: Buffer | string): T[] {
    if (this.failed) throw this.failed;
    this.buf = Buffer.concat([this.buf, typeof chunk === "string" ? Buffer.from(chunk, "utf8") : chunk]);
    const out: T[] = [];
    let nl: number;
    while ((nl = this.buf.indexOf(0x0a)) !== -1) {
      const line = this.buf.subarray(0, nl);
      this.buf = this.buf.subarray(nl + 1);
      out.push(this.decodeLine(line));
    }
    if (this.buf.length > MAX_FRAME_BYTES) this.fail("frame-too-large");
    return out;
  }

  private decodeLine(line: Buffer): T {
    if (line.length > MAX_FRAME_BYTES) this.fail("frame-too-large");
    let raw: unknown;
    try {
      raw = JSON.parse(line.toString("utf8"));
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
