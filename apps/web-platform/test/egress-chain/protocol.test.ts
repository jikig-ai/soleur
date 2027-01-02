// #11637 PR-3b2 (CTO G13, R7, R16, Q3; CLO memo section 15 item 8, L20): the egress chain channel's closed, versioned,
// typed message set. Every message validates; an unknown type, an extra field, a schema miss, a frame over the cap or a
// non-JSON line is a ChannelProtocolError (the reader closes the channel and the chain ends). Synthesized values only.
import { readFileSync } from "node:fs";
import { constants as osConstants } from "node:os";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { APPROVAL_STATUSES } from "@/server/approval/service";
import { VEND_REST_BODY_CAP_BYTES } from "@/server/approval/vend-rest-body";
import { VEND_AUDIT_KEYS, VEND_FLAG_SUBREASONS, VEND_SUBREASONS } from "@/server/credential-broker/vend-audit-keys";
import {
  ChannelSessionSchema,
  CHANNEL_APPROVAL_STATUSES,
  CHANNEL_AUDIT_KEYS,
  CHANNEL_EXIT_SIGNALS,
  CHANNEL_SUBREASONS,
  CHANNEL_FLAG_SUBREASONS,
  CHANNEL_PROTOCOL_VERSION,
  ChannelProtocolError,
  DispatcherMessageSchema,
  encodeFrame,
  FrameDecoder,
  HOOK_FAULT_OPS,
  HOOK_REQUEST_TYPES,
  HookMessageSchema,
  MAX_FRAME_BYTES,
  projectLiveApproval,
  routerCredentialVerifier,
} from "@/server/egress-chain/protocol";

const U = (n: number) => `0000000${n}-0000-4000-8000-00000000000${n}`;
const v = CHANNEL_PROTOCOL_VERSION;
const SUBKEY = Buffer.alloc(32, 7).toString("base64");
const VERIFIER = "a".repeat(64);
const HANDSHAKE = {
  v,
  type: "handshake",
  session: { binding: { sessionId: U(1), workspaceId: U(2), conversationId: U(3), requesterUserId: U(4) }, repositories: ["acme/widgets"], repositoryIds: [4242], defaultBranch: "trunk", credentialStandIn: "soleur-broker-placeholder" },
  subkey: SUBKEY,
  routerVerifier: VERIFIER,
} as const;
const ROW = {
  approval: { id: U(5), workspace_id: U(2), conversation_id: U(3), requested_by_user_id: U(4), tool_name: "credential_vend", action_sha256: "b".repeat(64), status: "approved" },
  requestCount: 1,
} as const;

const HOOK_VALID: unknown[] = [
  { v, type: "readFlag", id: 1 },
  { v, type: "readWebAccess", id: 2 },
  { v, type: "listLive", id: 3 },
  { v, type: "consume", id: 4, approvalId: U(5), hash: "b".repeat(64) },
  { v, type: "createVend", id: 5, request: { kind: "rest", host: "api.github.com", fields: { method: "POST", path: "/repos/acme/widgets/pulls" }, bodyBytes: 12 } },
  { v, type: "createVend", id: 6, request: { kind: "git-push", host: "github.com", fields: {} } },
  { v, type: "audit.vended", fields: { session: U(3), outcome: "vended", host: "api.github.com" } },
  { v, type: "audit.refused", fields: { session: U(3), outcome: "refused", reason: "no-approval" } },
  ...HOOK_FAULT_OPS.map((op) => ({ v, type: "fault", op })),
  { v, type: "fault", op: "injector-exit", code: 2, signal: null },
  { v, type: "fault", op: "injector-exit", code: null, signal: "SIGKILL" },
  { v, type: "probe.ok", id: 7 },
];

const DISPATCHER_VALID: unknown[] = [
  HANDSHAKE,
  { ...HANDSHAKE, session: { ...HANDSHAKE.session, repositoryIds: [1, Number.MAX_SAFE_INTEGER] } },
  { v, type: "probe", id: 1 },
  { v, type: "readFlag.res", id: 1, flag: { on: true } },
  { v, type: "readFlag.res", id: 1, flag: { on: false, subreason: "fell-back" } },
  { v, type: "readWebAccess.res", id: 2, on: false },
  { v, type: "listLive.res", id: 3, rows: [ROW] },
  { v, type: "listLive.res", id: 3, rows: [] },
  { v, type: "consume.res", id: 4, result: { consumed: true } },
  { v, type: "consume.res", id: 4, result: { consumed: false, reason: "rpc_error", code: "PGRST301" } },
  { v, type: "createVend.res", id: 5, outcome: { ok: true, approvalId: U(5), created: true, notify: true, expiresAt: "2026-12-11T13:00:00Z", requestCount: 1, afterUsedApproval: false, status: "pending" } },
  { v, type: "createVend.res", id: 5, outcome: { ok: false, reason: "invalid-action", subreason: "bad_payload" } },
  { v, type: "createVend.res", id: 5, outcome: { ok: false, reason: "denied-recently", liftsAt: "2026-12-11T13:00:00Z" } },
  { v, type: "createVend.res", id: 5, outcome: { ok: false, reason: "cap", capScope: "workspace" } },
  { v, type: "error.res", id: 3, code: "PGRST301" },
  { v, type: "error.res", id: 3 },
];

describe("every G13 message validates", () => {
  it.each(HOOK_VALID.map((m) => [JSON.stringify(m).slice(0, 80), m]))("hook -> dispatcher: %s", (_n, m) => {
    expect(HookMessageSchema.safeParse(JSON.parse(JSON.stringify(m))).success).toBe(true);
  });
  it.each(DISPATCHER_VALID.map((m) => [JSON.stringify(m).slice(0, 80), m]))("dispatcher -> hook: %s", (_n, m) => {
    expect(DispatcherMessageSchema.safeParse(JSON.parse(JSON.stringify(m))).success).toBe(true);
  });
  it("the two directions do not share a message (a hook cannot send a handshake; the dispatcher cannot send a request)", () => {
    for (const m of HOOK_VALID) expect(DispatcherMessageSchema.safeParse(m).success, JSON.stringify(m)).toBe(false);
    for (const m of DISPATCHER_VALID) expect(HookMessageSchema.safeParse(m).success, JSON.stringify(m)).toBe(false);
  });
});

describe("a schema miss is refused", () => {
  const bad: Array<[string, unknown, "hook" | "dispatcher"]> = [
    ["an unknown type", { v, type: "readToken", id: 1 }, "hook"],
    ["an unknown dispatcher type", { v, type: "shutdown" }, "dispatcher"],
    ["another version", { v: 2, type: "readFlag", id: 1 }, "hook"],
    ["no version", { type: "readFlag", id: 1 }, "hook"],
    ["an extra field (zod would strip it by default)", { v, type: "readFlag", id: 1, workspaceId: U(2) }, "hook"],
    ["a request carrying the conversation (B-7: the dispatcher fills it)", { v, type: "listLive", id: 3, conversationId: U(3) }, "hook"],
    ["createVend carrying a hash (memo item 2)", { v, type: "createVend", id: 5, request: { kind: "rest", host: "api.github.com", fields: {}, bodyBytes: 1, hash: "b".repeat(64) } }, "hook"],
    ["createVend carrying a body", { v, type: "createVend", id: 5, request: { kind: "rest", host: "api.github.com", fields: {}, body: "x" } }, "hook"],
    ["an audit key outside B-4", { v, type: "audit.vended", fields: { session: U(3), path: "/repos/acme/widgets" } }, "hook"],
    ["an audit value that is not a string", { v, type: "audit.vended", fields: { session: 3 } }, "hook"],
    ["audit.refused without a reason", { v, type: "audit.refused", fields: { session: U(3) } }, "hook"],
    ["a fault op outside the closed set", { v, type: "fault", op: "boom" }, "hook"],
    ["a fault carrying error text (R16)", { v, type: "fault", op: "uncaught", message: "TypeError: x is undefined" }, "hook"],
    ["an injector exit code outside 0-255", { v, type: "fault", op: "injector-exit", code: 256, signal: null }, "hook"],
    ["an injector exit signal outside the closed set", { v, type: "fault", op: "injector-exit", code: null, signal: "SIGNOPE" }, "hook"],
    ["an exit signal spelled as free text", { v, type: "fault", op: "injector-exit", code: null, signal: "killed by OOM" }, "hook"],
    ["an exit code on a fault that is not injector-exit", { v, type: "fault", op: "uncaught", code: 1, signal: null }, "hook"],
    ["a create subreason outside the core's closed set", { v, type: "createVend.res", id: 5, outcome: { ok: false, reason: "approval-unavailable", subreason: "connection to 10.0.1.5 refused" } }, "dispatcher"],
    // CTO fix-round R9: a well-formed label that is not a member is refused too (the enum, not a charset, is the check).
    ["a well-formed create subreason that is not a member", { v, type: "createVend.res", id: 5, outcome: { ok: false, reason: "approval-unavailable", subreason: "not-a-subreason" } }, "dispatcher"],
    ["a negative id", { v, type: "readFlag", id: -1 }, "hook"],
    ["a fractional id", { v, type: "probe.ok", id: 1.5 }, "hook"],
    ["a handshake with a 31-byte subkey", { ...HANDSHAKE, subkey: Buffer.alloc(31).toString("base64") }, "dispatcher"],
    ["a handshake with an upper-case verifier", { ...HANDSHAKE, routerVerifier: "A".repeat(64) }, "dispatcher"],
    ["a handshake carrying the router credential itself (CLO L20)", { ...HANDSHAKE, routerCredential: "Basic eA==" }, "dispatcher"],
    ["a handshake carrying a token (memo item 2)", { ...HANDSHAKE, token: "ghs_synthesized" }, "dispatcher"],
    ["a handshake without the verifier", { v, type: "handshake", session: HANDSHAKE.session, subkey: SUBKEY }, "dispatcher"],
    ["a binding id that is not a UUID", { ...HANDSHAKE, session: { ...HANDSHAKE.session, binding: { ...HANDSHAKE.session.binding, workspaceId: "ws-1" } } }, "dispatcher"],
    ["a live row carrying the canonical action (data minimization)", { v, type: "listLive.res", id: 3, rows: [{ ...ROW, approval: { ...ROW.approval, canonical_action: { path: "/x" } } }] }, "dispatcher"],
    ["a live row with an unknown status", { v, type: "listLive.res", id: 3, rows: [{ ...ROW, approval: { ...ROW.approval, status: "live" } }] }, "dispatcher"],
    ["a flag that is on with a subreason", { v, type: "readFlag.res", id: 1, flag: { on: true, subreason: "off" } }, "dispatcher"],
    ["a consume that is true as a string", { v, type: "consume.res", id: 4, result: { consumed: "true" } }, "dispatcher"],
  ];
  it.each(bad)("%s", (_n, m, dir) => {
    const schema = dir === "hook" ? HookMessageSchema : DispatcherMessageSchema;
    expect(schema.safeParse(m).success).toBe(false);
  });
});

// PR-3e (CTO N7, N8): the one check of the two values the injector's config is rendered from.
describe("the handshake session's stand-in and repository ids", () => {
  const withSession = (over: Record<string, unknown>) => {
    const session: Record<string, unknown> = { ...HANDSHAKE.session, ...over };
    for (const k of Object.keys(over)) if (over[k] === undefined) delete session[k];
    return session;
  };
  const accepts = (over: Record<string, unknown>) => ChannelSessionSchema.safeParse(withSession(over)).success && DispatcherMessageSchema.safeParse({ ...HANDSHAKE, session: withSession(over) }).success;
  const refuses = (over: Record<string, unknown>) => !ChannelSessionSchema.safeParse(withSession(over)).success && !DispatcherMessageSchema.safeParse({ ...HANDSHAKE, session: withSession(over) }).success;

  it("control: the unchanged session, 64 ids and the largest safe id pass", () => {
    expect(accepts({})).toBe(true);
    expect(accepts({ repositoryIds: Array.from({ length: 64 }, (_, i) => i + 1) })).toBe(true);
    expect(accepts({ repositoryIds: [Number.MAX_SAFE_INTEGER] })).toBe(true);
  });

  it.each([
    ["missing", undefined],
    ["empty", []],
    ["zero", [0]],
    ["negative", [-1]],
    ["a fraction", [1.5]],
    ["above the safe range", [Number.MAX_SAFE_INTEGER + 1]],
    ["a duplicate", [7, 7]],
    ["65 ids", Array.from({ length: 65 }, (_, i) => i + 1)],
    ["a string", ["7"]],
  ])("repositoryIds %s -> refused", (_n, repositoryIds) => {
    expect(refuses({ repositoryIds })).toBe(true);
  });

  // #14893: null is "unknown" and crosses as such; a missing one is a schema miss, never read as unknown or as `main`.
  it.each([["trunk"], ["Release"], ["release/2026.1"], ["feature+x"], ["b".repeat(255)], [null]])("defaultBranch %j -> accepted, and unchanged", (defaultBranch) => {
    expect(accepts({ defaultBranch })).toBe(true);
    expect(ChannelSessionSchema.parse(withSession({ defaultBranch })).defaultBranch).toBe(defaultBranch);
  });
  it.each([
    ["missing", undefined],
    ["empty", ""],
    ["with a space", "a b"],
    ["a trailing newline", "trunk\n"],
    ["with a NUL", "a\u0000"],
    ["over 255 characters", "b".repeat(256)],
    ["a number", 7],
  ])("defaultBranch %s -> refused", (_n, defaultBranch) => {
    expect(refuses({ defaultBranch })).toBe(true);
  });

  it.each([
    ["missing", undefined],
    ["empty", ""],
    ["with a space", "stand in"],
    ["with a newline", "stand\nin"],
    ["a trailing newline", "standin\n"],
    ["not ASCII", "stand\u00efn"],
    ["over 256 characters", "s".repeat(257)],
  ])("credentialStandIn %s -> refused", (_n, credentialStandIn) => {
    expect(refuses({ credentialStandIn })).toBe(true);
  });
});

describe("frames", () => {
  it("encodeFrame is one JSON line; FrameDecoder splits chunks at newlines and validates each", () => {
    const d = new FrameDecoder(HookMessageSchema);
    const a = encodeFrame({ v, type: "readFlag", id: 1 });
    const b = encodeFrame({ v, type: "fault", op: "uncaught" });
    expect(a.endsWith("\n")).toBe(true);
    expect(a.slice(0, -1)).not.toContain("\n");
    const joined = a + b;
    expect(d.push(joined.slice(0, 5))).toEqual([]);
    expect(d.push(joined.slice(5, a.length + 3))).toEqual([{ v, type: "readFlag", id: 1 }]);
    expect(d.push(Buffer.from(joined.slice(a.length + 3)))).toEqual([{ v, type: "fault", op: "uncaught" }]);
  });

  it.each([
    ["not JSON", "readFlag\n", "not-json"],
    ["an unknown type", `${JSON.stringify({ v, type: "nope", id: 1 })}\n`, "schema"],
    ["an extra field", `${JSON.stringify({ v, type: "readFlag", id: 1, x: 1 })}\n`, "schema"],
  ])("%s throws ChannelProtocolError and the decoder stays failed", (_n, line, failure) => {
    const d = new FrameDecoder(HookMessageSchema);
    expect(() => d.push(line)).toThrow(ChannelProtocolError);
    try {
      d.push(line);
    } catch (e) {
      expect((e as ChannelProtocolError).failure).toBe(failure);
    }
    // A valid frame after the failure is still refused: the channel is closed.
    expect(() => d.push(encodeFrame({ v, type: "readFlag", id: 2 }))).toThrow(ChannelProtocolError);
  });

  it("a frame split inside a multi-byte character decodes intact (bytes are split at the newline, then decoded)", () => {
    const msg = { v, type: "createVend", id: 9, request: { kind: "rest", host: "api.github.com", fields: { title: "café ✓ 😀" }, bodyBytes: 12 } } as const;
    const bytes = Buffer.from(encodeFrame(msg), "utf8");
    // Every split point, including each byte inside the 2-, 3- and 4-byte sequences.
    for (let at = 1; at < bytes.length; at++) {
      const d = new FrameDecoder(HookMessageSchema);
      expect(d.push(bytes.subarray(0, at)), `split at ${at}`).toEqual([]);
      expect(d.push(bytes.subarray(at)), `split at ${at}`).toEqual([msg]);
    }
    // One byte at a time.
    const d = new FrameDecoder(HookMessageSchema);
    const out: unknown[] = [];
    for (const b of bytes) out.push(...d.push(Buffer.from([b])));
    expect(out).toEqual([msg]);
  });

  it("a frame over MAX_FRAME_BYTES, complete or still open, is refused; a sender never encodes one", () => {
    const big = "x".repeat(MAX_FRAME_BYTES + 1);
    expect(() => new FrameDecoder(HookMessageSchema).push(`${big}\n`)).toThrow(/frame-too-large/);
    // No newline ever: the buffer cannot grow past the cap.
    const d = new FrameDecoder(HookMessageSchema);
    expect(() => d.push(big)).toThrow(/frame-too-large/);
    expect(() =>
      encodeFrame({ v, type: "createVend", id: 1, request: { kind: "rest", host: "api.github.com", fields: { blob: "y".repeat(MAX_FRAME_BYTES) }, bodyBytes: 1 } }),
    ).toThrow(ChannelProtocolError);
  });

  it("a REST body at the card's cap always fits: JSON in a JSON frame at most doubles (#13872)", () => {
    expect(2 * VEND_REST_BODY_CAP_BYTES + 8 * 1024).toBeLessThanOrEqual(MAX_FRAME_BYTES);
  });
});

describe("pins against the core's own lists", () => {
  it("CHANNEL_AUDIT_KEYS equals VEND_AUDIT_KEYS (B-4 keys only)", () => {
    expect([...CHANNEL_AUDIT_KEYS]).toEqual([...VEND_AUDIT_KEYS]);
  });
  it("CHANNEL_APPROVAL_STATUSES equals APPROVAL_STATUSES; CHANNEL_FLAG_SUBREASONS equals VEND_FLAG_SUBREASONS", () => {
    expect([...CHANNEL_APPROVAL_STATUSES].sort()).toEqual([...APPROVAL_STATUSES].sort());
    expect([...CHANNEL_FLAG_SUBREASONS]).toEqual([...VEND_FLAG_SUBREASONS]);
  });
  it("CHANNEL_SUBREASONS equals the core's full subreason set (a create outcome's subreason crosses only as a member)", () => {
    expect([...CHANNEL_SUBREASONS].sort()).toEqual([...VEND_SUBREASONS].sort());
  });
  it("CHANNEL_EXIT_SIGNALS holds every signal name this platform can report (a hook never sends one the schema refuses)", () => {
    for (const s of Object.keys(osConstants.signals)) expect(CHANNEL_EXIT_SIGNALS, s).toContain(s);
  });
  it("each direction's message type set is exactly the G13 set (a new request type is a reviewed edit here)", () => {
    const types = (schema: typeof HookMessageSchema | typeof DispatcherMessageSchema) =>
      schema.options.map((o) => (o.shape.type as unknown as { value: string }).value).sort();
    expect(types(HookMessageSchema)).toEqual(["audit.refused", "audit.vended", "consume", "createVend", "fault", "listLive", "probe.ok", "readFlag", "readWebAccess"]);
    expect(types(DispatcherMessageSchema)).toEqual(
      ["consume.res", "createVend.res", "error.res", "handshake", "listLive.res", "probe", "readFlag.res", "readWebAccess.res"],
    );
  });
  it("HOOK_REQUEST_TYPES is exactly the hook messages a `<type>.res` answers (one list for answer() and the channel client)", () => {
    const res = DispatcherMessageSchema.options.map((o) => (o.shape.type as unknown as { value: string }).value).filter((t) => t.endsWith(".res") && t !== "error.res");
    expect([...HOOK_REQUEST_TYPES].sort()).toEqual(res.map((t) => t.slice(0, -".res".length)).sort());
    expect(Object.isFrozen(HOOK_REQUEST_TYPES)).toBe(true);
  });
  it("the fault op set is closed and includes uncaught (R16) and handler-catch (F103)", () => {
    expect(HOOK_FAULT_OPS).toContain("uncaught");
    expect(HOOK_FAULT_OPS).toContain("handler-catch");
    expect(Object.isFrozen(HOOK_FAULT_OPS)).toBe(true);
  });
});

describe("projectLiveApproval (data minimization)", () => {
  it("carries exactly the row fields decideVend reads, and validates", () => {
    const full = {
      approval: {
        ...ROW.approval,
        canonical_action: { method: "POST", path: "/repos/acme/widgets/pulls" },
        expires_at: "2026-12-11T13:00:00Z",
        decided_at: null,
        decided_by: null,
        consumed_at: null,
        expired_at: null,
        revoked_at: null,
        revoked_by: null,
        unanswered_flagged_at: null,
        created_at: "2026-12-11T12:00:00Z",
        status: "approved" as const,
      },
      requestCount: 2,
    };
    const p = projectLiveApproval(full);
    expect(Object.keys(p.approval).sort()).toEqual(["action_sha256", "conversation_id", "id", "requested_by_user_id", "status", "tool_name", "workspace_id"]);
    expect(DispatcherMessageSchema.safeParse({ v, type: "listLive.res", id: 1, rows: [p] }).success).toBe(true);
  });
});

describe("routerCredentialVerifier (the cross-phase contract, CTO Q3)", () => {
  it("is the sha256 hex of the exact Proxy-Authorization value, scheme included", () => {
    expect(routerCredentialVerifier("Basic cm91dGVyOnN5bnRoZXNpemVk")).toMatch(/^[0-9a-f]{64}$/);
    expect(routerCredentialVerifier("Basic cm91dGVyOnN5bnRoZXNpemVk")).not.toBe(routerCredentialVerifier("basic cm91dGVyOnN5bnRoZXNpemVk"));
    expect(DispatcherMessageSchema.safeParse({ ...HANDSHAKE, routerVerifier: routerCredentialVerifier("Basic eDp5") }).success).toBe(true);
  });
});

describe("source guarantees (R7: neither core nor adapter)", () => {
  const src = readFileSync(join(__dirname, "../../server/egress-chain/protocol.ts"), "utf8");
  it("imports only zod/v4, node:crypto and types from the core's contract seam", () => {
    const specs = [...src.matchAll(/^import\s+(type\s+)?[^;]*?from\s+"([^"]+)";/gms)].map((m) => [m[2], Boolean(m[1])] as const);
    expect(specs).toEqual([
      ["node:crypto", false],
      ["zod/v4", false],
      ["@/server/credential-broker/intercept-contract", true],
    ]);
    const code = src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
    expect(code).not.toMatch(/egress-adapters|grpc|process\.env/i);
  });
});
