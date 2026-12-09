// #11637 PR-3b1 P4: the interceptor's edges the conformance table does not cover. The table (conformance/run.test.ts) is the
// spec for the decision order; these pin the AC-B21 fast_forward cache, the adapter-facing exports and the never-reject rule.
// Synthesized fixtures only.
import { describe, expect, it, vi } from "vitest";

import {
  createInterceptor,
  internalReply,
  isGithubInjectHost,
  normalizeHost,
  VEND_BODY_CAP_BYTES,
  type InterceptDeps,
  type InterceptedRequest,
} from "@/server/credential-broker/intercept";
import { coreHarness } from "./conformance/harness-core";
import { approvalId, STAND_IN, type RequestSpec } from "./conformance/world";
import { buildPack, commit, DEFAULT_CAPS, receivePackBody } from "./git-pack-fixture";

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
    const api = internalReply("api.github.com:443");
    expect(api).toMatchObject({ status: 403, contentType: "application/json" });
    expect(JSON.parse(api.body)).toMatchObject({ reason: "internal" });
    expect(Object.keys(JSON.parse(api.body))).toEqual(["message", "reason"]);
    expect(internalReply("github.com")).toMatchObject({ status: 403, contentType: "text/plain" });
    expect(internalReply("example.com").contentType).toBe("text/plain");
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
    ["body() rejects", () => Promise.reject(new Error("/private/path?token=x"))],
    ["body() answers a non-body", () => Promise.resolve({ bytes: "not bytes", complete: true } as never)],
  ])("%s: deny internal, audited once, no flag read, no error text", async (_n, body) => {
    const d = deps();
    const v = await createInterceptor(d, session, { connect: false, sni: false, duplicateHeaders: false }).decide(request(body));
    expect(v).toMatchObject({ outcome: "deny", reason: "internal" });
    expect(JSON.stringify(v)).not.toContain("private");
    expect(d.refused).toHaveBeenCalledTimes(1);
    expect(d.refused.mock.calls[0][0]).toMatchObject({ source: "intercept", reason: "internal", host: "api.github.com" });
    expect(d.readFlag).not.toHaveBeenCalled();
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
