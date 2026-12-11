// #11637 PR-3b1 P4: the interceptor's edges the conformance table does not cover. The table (conformance/run.test.ts) is the
// spec for the decision order; these pin the AC-B21 fast_forward cache, the adapter-facing exports and the never-reject rule.
// Synthesized fixtures only.
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { canonicalizeVendAction, computeActionHashWithKey } from "@/server/approval/canonical";
import type { LiveApproval } from "@/server/approval/service";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import {
  createInterceptor,
  internalReply,
  isGithubInjectHost,
  normalizeHost,
  VEND_BODY_CAP_BYTES,
  type InterceptDeps,
  type InterceptedRequest,
} from "@/server/credential-broker/intercept";
import { vendAgentText } from "@/server/credential-broker/vend-agent-text";
import { VEND_FLAG_READ_DEADLINE_MS, VEND_WEB_READ_DEADLINE_MS } from "@/server/credential-broker/vend-limits";
import type { VendCreateOutcome, VendCreateRequest } from "@/server/credential-broker/vend-create";
import { stripComments } from "../approval/source-scan";
import { coreHarness } from "./conformance/harness-core";
import { approvalId, STAND_IN, type RequestSpec } from "./conformance/world";
import { GIT_RECEIVE_PACK_RESULT, GIT_UPLOAD_PACK_RESULT, gitShows } from "./git-client-decode";
import { buildPack, chain, commit, DEFAULT_CAPS, receivePackBody } from "./git-pack-fixture";

// #13871 (CTO G3): every reply's text context is observed. A pass-through spy: every text is the real one.
vi.mock("@/server/credential-broker/vend-agent-text", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/credential-broker/vend-agent-text")>();
  return { ...actual, vendAgentText: vi.fn(actual.vendAgentText) };
});

const OLD = "0123456789abcdef0123456789abcdef01234567";
const PUSHED = commit([OLD], { message: "intercept.test: synthesized push" });

function push(pack: Buffer): RequestSpec {
  const body = new Uint8Array(receivePackBody({ updates: [{ old: OLD, new: PUSHED.oid, ref: "refs/heads/feature" }], capabilities: DEFAULT_CAPS, pack }));
  return {
    method: "POST",
    host: "github.com",
    connectTarget: "github.com:443",
    sni: "github.com",
    requestTarget: "/acme/widgets.git/git-receive-pack",
    headers: [
      ["Host", "github.com"],
      ["Authorization", `Bearer ${STAND_IN}`],
      ["Content-Type", "application/x-git-receive-pack-request"],
      ["Content-Length", String(body.length)],
    ],
    body,
    complete: true,
  };
}
const FULL = buildPack([{ type: "commit", content: PUSHED.content }]);
const EMPTY = buildPack([]);

describe("server-side fast_forward is cached per (repository, old, new) for the interceptor's lifetime (AC-B21)", () => {
  it("a retry whose pack no longer proves the walk hashes the same action as the first push", async () => {
    const [first, retry] = await coreHarness().run({ steps: [{ do: "send", req: push(FULL) }, { do: "send", req: push(EMPTY) }] });
    expect(first).toMatchObject({ outcome: "pending", reason: "no-approval", approvalId: approvalId(1), rowsCreated: 1 });
    // The same hash finds the row the first push created: pending, no new row.
    expect(retry).toMatchObject({ outcome: "pending", reason: "pending", approvalId: approvalId(1), rowsCreated: 0 });
  });

  it("control: a fresh interceptor given the pack that proves nothing hashes another action (fast_forward unknown)", async () => {
    const [proved] = await coreHarness().run({ steps: [{ do: "send", req: push(FULL) }] });
    const [unproved] = await coreHarness().run({ steps: [{ do: "send", req: push(EMPTY) }] });
    expect(unproved.actionHash).not.toBeNull();
    expect(unproved.actionHash).not.toBe(proved.actionHash);
  });
});

describe("what an adapter imports from intercept.ts (F83)", () => {
  it("re-exports the one host normalizer, the inject-host test and the body cap", () => {
    expect(normalizeHost("API.GITHUB.COM:443")).toEqual({ kind: "inject", host: "api.github.com" });
    expect(isGithubInjectHost("github.com")).toBe(true);
    expect(VEND_BODY_CAP_BYTES).toBe(3 * 1024 * 1024);
  });

  it("internalReply renders `internal` as the core renders every reply: JSON on the API hosts, text elsewhere", () => {
    const api = internalReply({ host: "api.github.com:443", method: "POST", requestTarget: "/repos/acme/widgets/pulls" });
    expect(api).toMatchObject({ status: 403, contentType: "application/json" });
    expect(typeof api.body).toBe("string");
    const body = typeof api.body === "string" ? api.body : "";
    expect(JSON.parse(body)).toMatchObject({ reason: "internal" });
    expect(Object.keys(JSON.parse(body))).toEqual(["message", "reason"]);
    expect(internalReply({ host: "github.com", method: "GET", requestTarget: "/acme/widgets.git/info/refs?service=git-upload-pack" })).toMatchObject({
      status: 403,
      contentType: "text/plain",
    });
    expect(internalReply({ host: "example.com" }).contentType).toBe("text/plain");
  });

  // CTO T3: a fault-path reply on a git POST leg is the git-protocol reply, so git shows the text instead of a bare
  // `RPC failed; HTTP 403` (the P1 symptom the core's own replies fixed). The leg test is run()'s own (`gitLegOf`).
  it("internalReply on the receive-pack POST is the git reply: the internal text on side-band 3 (not parsed: git's defaults)", () => {
    const r = internalReply({ host: "github.com", method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack" });
    expect(r).toMatchObject({ status: 200, contentType: GIT_RECEIVE_PACK_RESULT });
    expect(gitShows(GIT_RECEIVE_PACK_RESULT, r.body as Uint8Array)).toEqual([`remote: ${vendAgentText("internal", {})}`, "fatal: the remote end hung up unexpectedly"]);
  });

  it("internalReply on the upload-pack POST is one ERR pkt-line", () => {
    const r = internalReply({ host: "github.com", method: "POST", requestTarget: "/acme/widgets.git/git-upload-pack" });
    expect(r).toMatchObject({ status: 200, contentType: GIT_UPLOAD_PACK_RESULT });
    expect(gitShows(GIT_UPLOAD_PACK_RESULT, r.body as Uint8Array)).toEqual([`fatal: remote error: ${vendAgentText("internal", {})}`]);
  });

  it.each([
    ["no method", { host: "github.com", requestTarget: "/acme/widgets.git/git-receive-pack" }],
    ["no request-target", { host: "github.com", method: "POST" }],
    ["a null request-target", { host: "github.com", method: "POST", requestTarget: null }],
    ["an unparseable request-target", { host: "github.com", method: "POST", requestTarget: "/acme/widgets.git/../git-receive-pack" }],
    ["a non-string method", { host: "github.com", method: 7 as unknown as string, requestTarget: "/acme/widgets.git/git-receive-pack" }],
    ["the git path on another host", { host: "api.github.com", method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack" }],
    ["a GET of the git path", { host: "github.com", method: "GET", requestTarget: "/acme/widgets.git/git-receive-pack" }],
  ])("internalReply with %s: no git leg, today's reply", (_n, req) => {
    const r = internalReply(req);
    expect(r.status).toBe(403);
    expect(typeof r.body).toBe("string");
  });

  it("internalReply never throws on a request the adapter could not read", () => {
    for (const bad of [{}, { host: null, method: null, requestTarget: null }, null as never, "github.com" as never]) {
      expect(() => internalReply(bad)).not.toThrow();
      expect(internalReply(bad)).toMatchObject({ status: 403, contentType: "text/plain" });
    }
  });
});

// Review of #13848 fix round 2 (arch #5): `decodeGzipMember` reads `info` (the engine's consumed length) and `crc32`, which a
// zlib without them does not have. It must throw, not answer, and decide() must map the throw to internal/exception.
describe("a node:zlib without `info` or `crc32` fails closed (arch #5)", () => {
  afterEach(() => {
    vi.doUnmock("node:zlib");
    vi.resetModules();
  });

  it("decodeGzipMember throws, and decide() on a gzip upload-pack POST is deny internal/exception", async () => {
    vi.resetModules();
    vi.doMock("node:zlib", async (importOriginal) => {
      const real = await importOriginal<typeof import("node:zlib")>();
      // An inflate that ignores `info` (it answers the bare buffer), and no crc32.
      return { ...real, default: { ...real, crc32: undefined }, crc32: undefined, inflateRawSync: (b: Buffer, o?: { maxOutputLength?: number }) => real.inflateRawSync(b, { maxOutputLength: o?.maxOutputLength }) };
    });
    const { decodeGzipMember } = await import("@/server/credential-broker/classify");
    const gz = new Uint8Array(gzipSync(Buffer.from("0032want 0123456789abcdef0123456789abcdef01234567\n0000")));
    expect(() => decodeGzipMember(gz, VEND_BODY_CAP_BYTES)).toThrow();
    const fresh = await import("@/server/credential-broker/intercept");
    const { d, refused } = writeDeps();
    const v = await fresh.createInterceptor(d, SESSION, CAPS).decide({
      method: "POST",
      host: "github.com",
      connectTarget: null,
      sni: null,
      requestTarget: "/acme/widgets.git/git-upload-pack",
      headers: [["Host", "github.com"], ["Content-Type", "application/x-git-upload-pack-request"], ["Content-Encoding", "gzip"], ["Content-Length", String(gz.length)]],
      body: async () => ({ bytes: gz, complete: true }),
    });
    expect(v).toMatchObject({ outcome: "deny", reason: "internal", subreason: "exception" });
    expect(refused.mock.calls.map((c) => c[0])).toMatchObject([{ source: "intercept", reason: "internal", subreason: "exception" }]);
  });
});

describe("decide() never rejects", () => {
  const deps = (): InterceptDeps & { refused: ReturnType<typeof vi.fn> } => {
    const refused = vi.fn();
    return {
      refused,
      readFlag: vi.fn(async () => ({ on: true as const })),
      readWebAccess: vi.fn(async () => true),
      listLive: vi.fn(async () => []),
      consume: vi.fn(async () => ({ consumed: true as const })),
      audit: { vended: vi.fn(), refused },
      randomId: () => "bbbbbbbb-0000-4000-8000-000000000001",
      actionHashKey: () => Buffer.alloc(32, 1),
      createVend: vi.fn(),
    };
  };
  const session = {
    binding: {
      sessionId: "44444444-4444-4444-8444-444444444444",
      workspaceId: "11111111-1111-4111-8111-111111111111",
      conversationId: "22222222-2222-4222-8222-222222222222",
      requesterUserId: "33333333-3333-4333-8333-333333333333",
    },
    repositories: ["acme/widgets"],
  };
  const request = (body: InterceptedRequest["body"]): InterceptedRequest => ({
    method: "GET",
    host: "api.github.com",
    connectTarget: null,
    sni: null,
    requestTarget: "/repos/acme/widgets/issues",
    headers: [["Host", "api.github.com"]],
    body,
  });

  it.each([
    ["body() rejects", () => Promise.reject(new Error("/private/path?token=x")), "exception"],
    ["body() answers a non-body", () => Promise.resolve({ bytes: "not bytes", complete: true } as never), "body-shape"],
  ])("%s: deny internal/%s, audited once with that subreason, no flag read, no error text", async (_n, body, subreason) => {
    const d = deps();
    const v = await createInterceptor(d, session, { connect: false, sni: false, duplicateHeaders: false }).decide(request(body));
    expect(v).toMatchObject({ outcome: "deny", reason: "internal", subreason });
    expect(JSON.stringify(v)).not.toContain("private");
    expect(d.refused).toHaveBeenCalledTimes(1);
    expect(d.refused.mock.calls[0][0]).toMatchObject({ source: "intercept", reason: "internal", subreason, host: "api.github.com" });
    expect(d.readFlag).not.toHaveBeenCalled();
  });

  it("an exception inside the core (a malformed header list) is internal/exception, audited once", async () => {
    const d = deps();
    const v = await createInterceptor(d, session, { connect: false, sni: false, duplicateHeaders: false }).decide({ ...request(async () => ({ bytes: new Uint8Array(0), complete: true })), headers: null as never });
    expect(v).toMatchObject({ outcome: "deny", reason: "internal", subreason: "exception" });
    expect(d.refused).toHaveBeenCalledTimes(1);
    expect(d.refused.mock.calls[0][0]).toMatchObject({ source: "intercept", reason: "internal", subreason: "exception" });
  });

  it("a failing audit sink changes nothing", async () => {
    const d = deps();
    d.refused.mockImplementation(() => {
      throw new Error("sink down");
    });
    const v = await createInterceptor(d, session, { connect: false, sni: false, duplicateHeaders: false }).decide(
      request(() => Promise.resolve({ bytes: new Uint8Array(VEND_BODY_CAP_BYTES + 1), complete: true })),
    );
    expect(v).toMatchObject({ outcome: "deny", reason: "body-too-large" });
  });
});

// CTO 2026-12-11 (AC-B4, Phase 10): the gate's flag and web-access re-reads each have a 5 s core deadline. The injector sets no
// deadline on the transform call and git none, so without it a hung dispatcher held the agent's git for the channel's 30 s.
describe("gate read deadlines (AC-B4)", () => {
  afterEach(() => {
    vi.useRealTimers();
  });
  const hang = <T,>() => new Promise<T>(() => {});
  const read = (): InterceptedRequest => ({
    method: "GET",
    host: "api.github.com",
    connectTarget: null,
    sni: null,
    requestTarget: "/repos/acme/widgets/issues",
    headers: [["Host", "api.github.com"]],
    body: async () => ({ bytes: new Uint8Array(0), complete: true }),
  });

  it("a flag read that never answers refuses flag-off/read-failed at the deadline, not before, with no web-access read", async () => {
    vi.useFakeTimers();
    const { d, refused } = writeDeps();
    const readWeb = vi.fn(async () => true);
    const p = createInterceptor({ ...d, readFlag: () => hang(), readWebAccess: readWeb }, SESSION, CAPS).decide(read());
    let settled = false;
    void p.then(() => (settled = true));
    await vi.advanceTimersByTimeAsync(VEND_FLAG_READ_DEADLINE_MS - 1);
    expect(settled).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    await expect(p).resolves.toMatchObject({ outcome: "deny", reason: "flag-off", subreason: "read-failed" });
    expect(readWeb).not.toHaveBeenCalled();
    expect(refused.mock.calls.map((c) => c[0])).toMatchObject([{ reason: "flag-off", subreason: "read-failed" }]);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("a web-access read that never answers (flag on) refuses approval-unavailable/web-read-failed at the deadline", async () => {
    vi.useFakeTimers();
    const { d } = writeDeps();
    const p = createInterceptor({ ...d, readWebAccess: () => hang() }, SESSION, CAPS).decide(read());
    let settled = false;
    void p.then(() => (settled = true));
    await vi.advanceTimersByTimeAsync(VEND_WEB_READ_DEADLINE_MS - 1);
    expect(settled).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    await expect(p).resolves.toMatchObject({ outcome: "deny", reason: "approval-unavailable", subreason: "web-read-failed" });
    expect(vi.getTimerCount()).toBe(0);
  });

  it("answers that arrive after the deadline (flag on, web on) inject nothing", async () => {
    vi.useFakeTimers();
    const { d } = writeDeps();
    const late = <T,>(v: T) => () => new Promise<T>((r) => setTimeout(() => r(v), VEND_FLAG_READ_DEADLINE_MS + 10));
    const p = createInterceptor({ ...d, readFlag: late({ on: true as const }) }, SESSION, CAPS).decide(read());
    await vi.advanceTimersByTimeAsync(VEND_FLAG_READ_DEADLINE_MS + 20);
    await expect(p).resolves.toMatchObject({ outcome: "deny", reason: "flag-off", subreason: "read-failed" });
    const q = createInterceptor({ ...d, readWebAccess: late(true) }, SESSION, CAPS).decide(read());
    await vi.advanceTimersByTimeAsync(VEND_WEB_READ_DEADLINE_MS + 20);
    await expect(q).resolves.toMatchObject({ outcome: "deny", reason: "approval-unavailable", subreason: "web-read-failed" });
  });

  it("must-pass: reads that answer just inside their deadlines decide normally (a read injects)", async () => {
    vi.useFakeTimers();
    const { d } = writeDeps();
    const soon = <T,>(v: T, ms: number) => () => new Promise<T>((r) => setTimeout(() => r(v), ms - 5));
    const p = createInterceptor({ ...d, readFlag: soon({ on: true as const }, VEND_FLAG_READ_DEADLINE_MS), readWebAccess: soon(true, VEND_WEB_READ_DEADLINE_MS) }, SESSION, CAPS).decide(read());
    await vi.advanceTimersByTimeAsync(VEND_FLAG_READ_DEADLINE_MS + VEND_WEB_READ_DEADLINE_MS);
    await expect(p).resolves.toMatchObject({ outcome: "inject" });
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Review of #13848: the write path's budgets, the fast_forward cache key and when it is written, the audit vocabulary, and
// one request_id per decide().
// ---------------------------------------------------------------------------------------------------------------------------

const BINDING = {
  sessionId: "44444444-4444-4444-8444-444444444444",
  workspaceId: "11111111-1111-4111-8111-111111111111",
  conversationId: "22222222-2222-4222-8222-222222222222",
  requesterUserId: "33333333-3333-4333-8333-333333333333",
};
const SESSION = { binding: BINDING, repositories: ["acme/widgets"] };
const CAPS = { connect: false, sni: false, duplicateHeaders: false };
const KEY = Buffer.alloc(32, 1);

/** Deps whose create records every request it is given; the list is empty unless `rows` is set. */
function writeDeps(o: { rows?: LiveApproval[]; create?: (p: VendCreateRequest) => unknown } = {}) {
  const created: VendCreateRequest[] = [];
  const refused = vi.fn();
  const vended = vi.fn();
  let n = 0;
  const randomId = vi.fn(() => `bbbbbbbb-0000-4000-8000-${String(++n).padStart(12, "0")}`);
  const d: InterceptDeps = {
    readFlag: async () => ({ on: true as const }),
    readWebAccess: async () => true,
    listLive: async () => o.rows ?? [],
    consume: async () => ({ consumed: true as const }),
    audit: { vended, refused },
    randomId,
    actionHashKey: () => KEY,
    createVend: async (p) => {
      created.push(p);
      return (o.create ? o.create(p) : { ok: true, approvalId: "aaaaaaaa-0000-4000-8000-000000000001", created: true, notify: true, expiresAt: "", requestCount: 1, afterUsedApproval: false }) as VendCreateOutcome;
    },
  };
  return { d, created, refused, vended, randomId };
}

const asRequest = (spec: RequestSpec): InterceptedRequest => ({
  method: spec.method,
  host: spec.host,
  connectTarget: spec.connectTarget,
  sni: spec.sni,
  requestTarget: spec.requestTarget,
  headers: spec.headers,
  body: async () => ({ bytes: new Uint8Array(spec.body), complete: spec.complete }),
});

function pushOf(updates: Array<{ old: string; new: string; ref: string }>, pack: Buffer, capabilities: readonly string[] = DEFAULT_CAPS): RequestSpec {
  const body = new Uint8Array(receivePackBody({ updates, capabilities, pack }));
  return { ...push(pack), body, headers: [["Host", "github.com"], ["Content-Type", "application/x-git-receive-pack-request"], ["Content-Length", String(body.length)]] };
}

const ffOf = (p: VendCreateRequest): unknown[] => (p.fields as { updates: Array<{ fast_forward?: unknown }> }).updates.map((u) => u.fast_forward);

describe("one push's walks share one parent-edge budget (review #13848 perf P1)", () => {
  it("100 updates whose walks need ~195k edges in all: the first walks answer, the ones past the budget are unknown", async () => {
    const { oids, objects } = chain(OLD, 2000);
    const tip = oids[1999];
    const updates = oids.slice(0, 100).map((old, i) => ({ old, new: tip, ref: `refs/heads/b${i}` }));
    const { d, created } = writeDeps();
    const v = await createInterceptor(d, SESSION, CAPS).decide(asRequest(pushOf(updates, buildPack(objects))));
    expect(v).toMatchObject({ outcome: "pending", reason: "no-approval" });
    const ff = ffOf(created[0]);
    expect(ff[0]).toBe("yes");
    expect(ff[99]).toBe("unknown");
    // Each walk costs 1,999 - i edges; 100k is spent part way through the list.
    const yes = ff.filter((f) => f === "yes").length;
    expect(yes).toBeGreaterThan(40);
    expect(yes).toBeLessThan(60);
  }, 30_000);
});

describe("the fast_forward cache (AC-B21; review #13848 userimpact F-UI-4, perf P3, data P3)", () => {
  it("the key holds `old`: (O1, N) proved yes does not answer (O2, N)", async () => {
    const o1 = OLD;
    const o2 = "fedcba9876543210fedcba9876543210fedcba98";
    const n = commit([o1], { message: "intercept.test: key holds old" });
    const { d, created } = writeDeps();
    const i = createInterceptor(d, SESSION, CAPS);
    await i.decide(asRequest(pushOf([{ old: o1, new: n.oid, ref: "refs/heads/a" }], buildPack([{ type: "commit", content: n.content }]))));
    await i.decide(asRequest(pushOf([{ old: o2, new: n.oid, ref: "refs/heads/a" }], EMPTY)));
    expect(created.map(ffOf)).toEqual([["yes"], ["unknown"]]);
  });

  it("the key holds `new`: (O, N1) proved yes does not answer (O, N2)", async () => {
    const n1 = commit([OLD], { message: "intercept.test: key holds new 1" });
    const n2 = commit([OLD], { message: "intercept.test: key holds new 2" });
    const { d, created } = writeDeps();
    const i = createInterceptor(d, SESSION, CAPS);
    await i.decide(asRequest(pushOf([{ old: OLD, new: n1.oid, ref: "refs/heads/a" }], buildPack([{ type: "commit", content: n1.content }]))));
    await i.decide(asRequest(pushOf([{ old: OLD, new: n2.oid, ref: "refs/heads/a" }], EMPTY)));
    expect(created.map(ffOf)).toEqual([["yes"], ["unknown"]]);
  });

  it("a push the canonical action refuses (a duplicated capability) pins nothing: the next push of the same update is computed afresh", async () => {
    const { d, created, refused } = writeDeps();
    const i = createInterceptor(d, SESSION, CAPS);
    const update = [{ old: OLD, new: PUSHED.oid, ref: "refs/heads/feature" }];
    const refusedPush = await i.decide(asRequest(pushOf(update, FULL, ["report-status", "report-status"])));
    expect(refusedPush).toMatchObject({ outcome: "deny", reason: "invalid-action" });
    expect(refused.mock.calls.map((c) => c[0])).toMatchObject([{ source: "decision", reason: "invalid-action" }]);
    await i.decide(asRequest(pushOf(update, EMPTY)));
    expect(created.map(ffOf)).toEqual([["unknown"]]);
  });
});

describe("the create's answers and the core's internal refusals are told apart (review #13848 obs P2-3, P2-4; pattern F-p2)", () => {
  const PR_BODY = new Uint8Array(Buffer.from('{"title":"Synthesized"}'));
  const restWrite: RequestSpec = {
    method: "POST",
    host: "api.github.com",
    connectTarget: null,
    sni: null,
    requestTarget: "/repos/acme/widgets/pulls",
    headers: [["Host", "api.github.com"], ["Content-Type", "application/json"], ["Content-Length", String(PR_BODY.length)]],
    body: PR_BODY,
    complete: true,
  };
  const intercepted = (deps: InterceptDeps) => createInterceptor(deps, SESSION, CAPS).decide(asRequest(restWrite));

  it.each([
    ["an unknown refusal", { ok: false, reason: "novel" }],
    ["no answer", null],
    ["ok with no approval id", { ok: true, approvalId: 7 }],
  ])("a create answering %s is internal/create-outcome", async (_n, answer) => {
    const { d, refused } = writeDeps({ create: () => answer });
    expect(await intercepted(d)).toMatchObject({ outcome: "deny", reason: "internal", subreason: "create-outcome" });
    expect(refused.mock.calls.at(-1)?.[0]).toMatchObject({ source: "intercept", reason: "internal", subreason: "create-outcome" });
  });

  it("a pending row with no string id is internal/pending-no-id", async () => {
    const action = canonicalizeVendAction("rest", "api.github.com", {
      method: "POST",
      repository: "acme/widgets",
      path: "/repos/acme/widgets/pulls",
      query: "",
      body_sha256: createHash("sha256").update(PR_BODY).digest("hex"),
    });
    const hash = computeActionHashWithKey({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: BINDING.workspaceId, conversationId: BINDING.conversationId, action }, KEY);
    const row = {
      id: 42,
      workspace_id: BINDING.workspaceId,
      conversation_id: BINDING.conversationId,
      requested_by_user_id: BINDING.requesterUserId,
      tool_name: CREDENTIAL_VEND_TOOL,
      action_sha256: hash,
      status: "pending",
    };
    const { d, refused } = writeDeps({ rows: [{ approval: row as never, requestCount: 1 }] });
    expect(await intercepted(d)).toMatchObject({ outcome: "deny", reason: "internal", subreason: "pending-no-id" });
    expect(refused.mock.calls.at(-1)?.[0]).toMatchObject({ source: "intercept", reason: "internal", subreason: "pending-no-id" });
  });

  it.each([
    ["bad_payload", "bad_payload"],
    ["rpc_error:PGRST000", "rpc_error:PGRST000"],
    ["PGRST116-not-listed", "unknown"],
    ["/private/path", "unknown"],
  ])("a create subreason %j reaches the verdict and the audit line as the same filtered value %j", async (sent, kept) => {
    const { d, refused } = writeDeps({ create: () => ({ ok: false, reason: "approval-unavailable", subreason: sent }) });
    const v = await intercepted(d);
    expect(v).toMatchObject({ outcome: "deny", reason: "approval-unavailable", subreason: kept });
    expect(refused.mock.calls.at(-1)?.[0]).toMatchObject({ source: "intercept", reason: "approval-unavailable", subreason: kept });
  });

  it("one decide() draws one request_id: the decision's line and the interceptor's line of one request carry it", async () => {
    const { d, refused, randomId } = writeDeps({ create: () => ({ ok: false, reason: "cap", capScope: "conversation" }) });
    expect(await intercepted(d)).toMatchObject({ outcome: "deny", reason: "cap" });
    const lines = refused.mock.calls.map((c) => c[0] as { source: string; request_id: string });
    expect(lines.map((l) => l.source)).toEqual(["decision", "intercept"]);
    expect(new Set(lines.map((l) => l.request_id)).size).toBe(1);
    expect(randomId).toHaveBeenCalledTimes(1);
    // The next request draws its own.
    await intercepted(d);
    expect(new Set(refused.mock.calls.map((c) => (c[0] as { request_id: string }).request_id)).size).toBe(2);
  });

  it("a passthrough draws no request_id", async () => {
    const { d, randomId } = writeDeps();
    const v = await createInterceptor(d, SESSION, CAPS).decide({ ...asRequest(restWrite), host: "example.com", headers: [["Host", "example.com"]] });
    expect(v).toEqual({ outcome: "passthrough" });
    expect(randomId).not.toHaveBeenCalled();
  });
});

describe("single-sourced predicates (review #13848 pattern F-p1, F-p7; design-simplicity F-a1)", () => {
  const read = (f: string) => readFileSync(join(__dirname, "../../server/credential-broker", f), "utf8");
  const code = (f: string) => stripComments(read(f), f);

  it("intercept.ts takes the zero-sha test from canonical.ts and the binding check from vend-decision.ts, and defines neither", () => {
    const src = code("intercept.ts");
    expect(src.match(/^import \{[^}]*\bisZeroCommitSha\b[^}]*\} from "@\/server\/approval\/canonical";$/gm)).toHaveLength(1);
    expect(src.match(/^import \{[^}]*\bisValidVendBinding\b[^}]*\} from "\.\/vend-decision";$/gm)).toHaveLength(1);
    expect(src).not.toMatch(/\/\^0\+\$\//);
    expect(src).not.toMatch(/\bisUuid\b/);
  });

  it("AuditClass is declared once, in classify.ts", () => {
    const declared = readdirSync(join(__dirname, "../../server/credential-broker"))
      .filter((f) => f.endsWith(".ts"))
      .filter((f) => /\btype AuditClass\s*=/.test(code(f)));
    expect(declared).toEqual(["classify.ts"]);
  });
});

// #13871 (CTO G3, CPO P-a, P-c): every refusal's text context carries `read`, true exactly when the method is `GET` or `HEAD`
// (byte for byte), so the method-override and unclassified texts name the cause of a read. The verdict is unchanged.
describe("textCtx.read follows the method on every refusal (#13871, CTO G3)", () => {
  const spy = vi.mocked(vendAgentText);
  // Braces: a function returned from beforeEach is run as its teardown, and mockClear returns the spy.
  beforeEach(() => {
    spy.mockClear();
  });

  const spec = (method: string, host: string, requestTarget: string, headers: Array<[string, string]> = []): RequestSpec => ({
    method,
    host,
    connectTarget: null,
    sni: null,
    requestTarget,
    headers: [["Host", host], ...headers],
    body: new Uint8Array(0),
    complete: true,
  });
  /** Each refusal site: steps 1-2 (host spelling), 3 (override query and header), 4 (the flag gate), 5 (classify). */
  const SITES: ReadonlyArray<[string, string, string, Array<[string, string]>, "flag-off" | null, string, string | undefined]> = [
    ["host-spelling", "api.github.com:8443", "/repos/acme/widgets/issues", [], null, "not-allowlisted", "host-spelling"],
    ["a _method query", "api.github.com", "/search/code?q=payment_method", [], null, "invalid-action", "method-override"],
    ["an override header", "api.github.com", "/repos/acme/widgets/issues", [["X-HTTP-Method-Override", "DELETE"]], null, "invalid-action", "method-override"],
    ["the flag gate", "api.github.com", "/repos/acme/widgets/issues", [], "flag-off", "flag-off", "off"],
    ["no repository", "api.github.com", "/user", [], null, "not-allowlisted", "no-repository"],
    ["off the allowlist", "api.github.com", "/repos/other/repo/issues", [], null, "not-allowlisted", "outside-allowlist"],
    ["no rule", "github.com", "/acme/widgets/archive/main.tar.gz", [], null, "unclassified", undefined],
  ];
  const METHODS: ReadonlyArray<[string, boolean]> = [["GET", true], ["HEAD", true], ["get", false], ["OPTIONS", false], ["PUT", false]];

  it.each(SITES.flatMap(([n, ...rest]) => METHODS.map(([m, read]) => [`${n}, ${m}: read=${read}`, ...rest, m, read] as const)))(
    "%s",
    async (_n, host, target, headers, gate, reason, subreason, method, read) => {
      const { d } = writeDeps();
      const deps: InterceptDeps = gate === "flag-off" ? { ...d, readFlag: async () => ({ on: false as const, subreason: "off" as const }) } : d;
      const v = await createInterceptor(deps, SESSION, CAPS).decide(asRequest(spec(method, host, target, headers)));
      expect(v).toMatchObject({ outcome: "deny", reason, ...(subreason ? { subreason } : {}) });
      expect(spy).toHaveBeenCalledTimes(1);
      expect(spy.mock.calls[0][1]).toMatchObject({ read });
      // The reply carries exactly the text of the context the core built.
      expect(JSON.stringify(v)).toContain(JSON.stringify(vendAgentText(reason as never, spy.mock.calls[0][1])).slice(1, -1));
    },
  );

  it("a pending reply's context carries read too (a POST write: false)", async () => {
    const { d } = writeDeps();
    const body = new Uint8Array(Buffer.from('{"title":"Synthesized"}'));
    const v = await createInterceptor(d, SESSION, CAPS).decide(
      asRequest({ ...spec("POST", "api.github.com", "/repos/acme/widgets/pulls", [["Content-Type", "application/json"], ["Content-Length", String(body.length)]]), body }),
    );
    expect(v).toMatchObject({ outcome: "pending", reason: "no-approval" });
    expect(spy.mock.calls.at(-1)?.[1]).toMatchObject({ read: false });
  });

  it("the read and write texts differ where the cause is named (control: the context reaches the text)", async () => {
    const texts = async (method: string) => {
      const { d } = writeDeps();
      const v = await createInterceptor(d, SESSION, CAPS).decide(asRequest(spec(method, "api.github.com", "/search/code?q=payment_method")));
      return (v as { reply: { body: string } }).reply.body;
    };
    const get = await texts("GET");
    expect(get).toContain("This read has `_method` in its query");
    expect(await texts("PUT")).not.toBe(get);
  });
});
