// #11637 PR-3b1 (F67, F88, F98, F103; CTO R1, R8): a decoded TransformRequestRequest -> TransformRequestResponse, over a fake
// interceptor (any object with `decide`), so nothing here depends on the real core's decisions. inject -> CONTINUE, always with
// a modified_request: the body() bytes, the stand-in from hook state as the one Authorization, owner and repo lowercased in
// the target (PR-3e, CTO E6, E7); deny and pending -> REJECT with the core's reply, text or git-protocol bytes; a
// passthrough at the injector, a rejected or throwing decide(), or an unknown outcome -> REJECT with the core's internal reply
// for the raw request's host, method and target (F103: the adapter renders no reply of its own; CTO T3: a git POST leg gets
// the git-protocol reply).
import { describe, expect, it, vi } from "vitest";

import type { BrokerReply, BrokerVerdict, InjectClass, InterceptedRequest } from "@/server/credential-broker/intercept-contract";
import { FORWARD_STRIPPED_HEADERS } from "@/server/credential-broker/classify";
import { internalReply } from "@/server/credential-broker/intercept";
import { vendAgentText } from "@/server/credential-broker/vend-agent-text";
import * as handlerModule from "@/server/egress-adapters/iron-proxy/handler";
import { handleTransformRequest, IRON_PROXY_CAPABILITIES } from "@/server/egress-adapters/iron-proxy/handler";
import { TransformAction, type HttpRequest, type TransformRequestRequest } from "@/server/egress-adapters/iron-proxy/types";

import { GIT_RECEIVE_PACK_RESULT, GIT_UPLOAD_PACK_RESULT, gitShows } from "../../credential-broker/git-client-decode";

const BODY = new Uint8Array([0x7b, 0x7d]);
const STAND_IN = "soleur-stand-in-synthesized";
/** The header the credential stage recognises, as the adapter writes it for the API hosts and for github.com. */
const API_AUTH = { Authorization: { values: [`token ${STAND_IN}`] } };
const GIT_AUTH = { Authorization: { values: [`Basic ${Buffer.from(`x-access-token:${STAND_IN}`).toString("base64")}`] } };
const handle = async (i: Parameters<typeof handleTransformRequest>[0], m: TransformRequestRequest, fault?: Parameters<typeof handleTransformRequest>[3]) =>
  (await handleTransformRequest(i, m, STAND_IN, fault)).res;
/** The core's internal reply for the test message's raw host, method and target (F103, CTO T3). */
const INTERNAL = internalReply({ host: "api.github.com", method: "POST", requestTarget: "/repos/octo-org/widget/pulls" });

function msg(headers: HttpRequest["headers"] = { Host: { values: ["api.github.com"] } }): TransformRequestRequest {
  return {
    context: { sni: "api.github.com", tunnel: { target: "api.github.com:443" } },
    request: { method: "POST", url: "/repos/octo-org/widget/pulls", host: "api.github.com", headers, body: BODY, remote_addr: "10.0.0.2:41000" },
  };
}

function fake(verdict: BrokerVerdict | (() => Promise<BrokerVerdict>)) {
  const seen: InterceptedRequest[] = [];
  return {
    seen,
    decide: vi.fn(async (req: InterceptedRequest) => {
      seen.push(req);
      return typeof verdict === "function" ? verdict() : verdict;
    }),
  };
}

const inject = (stripHeaders: readonly string[] = ["idempotency-key"], cls: Exclude<InjectClass, "graphql"> = "rest"): BrokerVerdict => ({
  outcome: "inject",
  class: cls,
  approvalId: cls === "rest" || cls === "git-push" ? "appr-1" : null,
  stripHeaders,
});
const forward = (stripHeaders: readonly string[] = FORWARD_STRIPPED_HEADERS): BrokerVerdict => ({ outcome: "forward", stripHeaders });
const jsonReply: BrokerReply = { status: 403, contentType: "application/json", body: '{"message":"no","reason":"graphql-refused"}' };
const textReply: BrokerReply = { status: 409, contentType: "text/plain", body: "approval pending: appr-2\n" };

function rejectOf(reply: BrokerReply) {
  const body = typeof reply.body === "string" ? new TextEncoder().encode(reply.body) : reply.body;
  return {
    action: TransformAction.TRANSFORM_ACTION_REJECT,
    response: { status_code: reply.status, headers: { "content-type": { values: [reply.contentType] } }, body },
  };
}

describe("IRON_PROXY_CAPABILITIES", () => {
  // `connect: true` is also what keeps the injector's always-on http/https/metrics listeners safe on loopback (review S-F5;
  // egress-chain.test.ts pins that they bind 127.0.0.1): the core then requires the CONNECT target on every request.
  it("declares CONNECT, SNI and duplicate headers, frozen (F84)", () => {
    expect(IRON_PROXY_CAPABILITIES).toEqual({ connect: true, sni: true, duplicateHeaders: true });
    expect(Object.isFrozen(IRON_PROXY_CAPABILITIES)).toBe(true);
  });
});

describe("handleTransformRequest", () => {
  it("hands decide() the translated request", async () => {
    const f = fake(inject([]));
    await handle(f, msg());
    expect(f.decide).toHaveBeenCalledTimes(1);
    expect(f.seen[0]).toMatchObject({ method: "POST", host: "api.github.com", connectTarget: "api.github.com:443", sni: "api.github.com", requestTarget: "/repos/octo-org/widget/pulls" });
  });

  // PR-3e: the credential attaches only where the stand-in is, so even a bare GET is rewritten: iron-proxy never forwards the
  // request it holds.
  it("a read inject (read, push-discovery) with an empty body -> CONTINUE with modified_request and the stand-in", async () => {
    for (const cls of ["read", "push-discovery"] as const) {
      for (const body of [undefined, new Uint8Array(0)]) {
        const m = msg({ Host: { values: ["github.com"] }, Accept: { values: ["*/*"] } });
        m.request = { ...m.request, method: "GET", url: "/octo-org/widget.git/info/refs?service=git-upload-pack", host: "github.com", body };
        expect(await handle(fake(inject([], cls)), m)).toEqual({
          action: TransformAction.TRANSFORM_ACTION_CONTINUE,
          modified_request: { ...m.request, headers: { Host: { values: ["github.com"] }, Accept: { values: ["*/*"] }, ...GIT_AUTH }, body: new Uint8Array(0) },
        });
      }
    }
  });

  // CTO T1 (R6's premise, "what is forwarded is what was scanned"): any inject whose body() bytes are non-empty carries
  // modified_request, a read included. An approved upload-pack POST forwards exactly the bytes the core scanned.
  it("a read inject with a non-empty body (an upload-pack POST) -> CONTINUE with modified_request carrying the body() bytes", async () => {
    let returned: Uint8Array | null = null;
    const f = {
      decide: async (req: InterceptedRequest): Promise<BrokerVerdict> => {
        returned = (await req.body()).bytes;
        return inject(["idempotency-key"], "read");
      },
    };
    const m = msg({ Host: { values: ["github.com"] }, "Content-Type": { values: ["application/x-git-upload-pack-request"] } });
    m.request = { ...m.request, url: "/octo-org/widget.git/git-upload-pack", host: "github.com" };
    let reads = 0;
    const wants = new TextEncoder().encode("0032want 0123456789012345678901234567890123456789\n00000009done\n");
    Object.defineProperty(m.request, "body", { enumerable: true, get: () => (reads++, wants.slice()) });
    const res = await handle(f, m);
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
    expect(res.modified_request).toEqual({
      method: "POST",
      url: "/octo-org/widget.git/git-upload-pack",
      host: "github.com",
      remote_addr: "10.0.0.2:41000",
      headers: { Host: { values: ["github.com"] }, "Content-Type": { values: ["application/x-git-upload-pack-request"] }, ...GIT_AUTH },
      body: wants,
    });
    expect(res.modified_request?.body).toBe(returned);
    expect(reads).toBe(1);
  });

  // CTO R8: F98 by construction. A write's approval covers the bytes body() returned, so those bytes are what iron-proxy forwards,
  // whatever it holds: a write always carries modified_request, every header kept but a stripped one.
  it("a write inject (rest, git-push) with no stripped header present -> CONTINUE with modified_request carrying the body() bytes", async () => {
    for (const cls of ["rest", "git-push"] as const) {
      let returned: Uint8Array | null = null;
      const f = {
        decide: async (req: InterceptedRequest): Promise<BrokerVerdict> => {
          returned = (await req.body()).bytes;
          return inject(["idempotency-key"], cls);
        },
      };
      const m = msg({ Host: { values: ["api.github.com"] }, Accept: { values: ["*/*"] } });
      let reads = 0;
      Object.defineProperty(m.request, "body", { enumerable: true, get: () => new Uint8Array([++reads]) });
      const res = await handle(f, m);
      expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
      expect(res.modified_request).toEqual({
        method: "POST",
        url: "/repos/octo-org/widget/pulls",
        host: "api.github.com",
        remote_addr: "10.0.0.2:41000",
        headers: { Host: { values: ["api.github.com"] }, Accept: { values: ["*/*"] }, ...API_AUTH },
        body: new Uint8Array([1]),
      });
      expect(res.modified_request?.body).toBe(returned);
      expect(reads).toBe(1);
    }
  });

  it("inject with a stripped header present -> CONTINUE with modified_request lacking every spelling of it, all else kept", async () => {
    const m = msg({
      Host: { values: ["api.github.com"] },
      "Idempotency-Key": { values: ["k1", "k2"] },
      " idempotency_KEY ": { values: ["k3"] },
      Accept: { values: ["application/json"] },
    });
    const res = await handle(fake(inject(["Idempotency-Key"])), m);
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
    expect(res.modified_request).toEqual({ ...m.request, headers: { Host: { values: ["api.github.com"] }, Accept: { values: ["application/json"] }, ...API_AUTH } });
    expect("response" in res).toBe(false);
  });

  it("forwards exactly the bytes body() returned when it modifies the request, even if the wire body would read differently twice (F98, row 46)", async () => {
    let returned: Uint8Array | null = null;
    const f = {
      decide: async (req: InterceptedRequest): Promise<BrokerVerdict> => {
        returned = (await req.body()).bytes;
        return inject();
      },
    };
    const m = msg({ "Idempotency-Key": { values: ["k"] }, "User-Agent": { values: ["gh"] } });
    let reads = 0;
    Object.defineProperty(m.request, "body", { enumerable: true, get: () => new Uint8Array([++reads]) });
    const res = await handle(f, m);
    expect(returned).toEqual(new Uint8Array([1]));
    expect(res.modified_request?.body).toBe(returned);
    expect(reads).toBe(1);
  });

  it("deny -> REJECT carrying the core's reply (status, content type, body)", async () => {
    const res = await handle(fake({ outcome: "deny", reason: "graphql-refused", reply: jsonReply }), msg());
    expect(res).toEqual(rejectOf(jsonReply));
  });

  it("a git-protocol reply (CTO R1) -> REJECT with its status, content type and exactly its bytes", async () => {
    const bytes = new Uint8Array([0x30, 0x30, 0x30, 0x39, 0x02, 0x68, 0x69, 0xe2, 0x80, 0xa6, 0x30, 0x30, 0x30, 0x30]);
    const git: BrokerReply = { status: 200, contentType: "application/x-git-receive-pack-result", body: bytes };
    const res = await handle(fake({ outcome: "pending", reason: "no-approval", approvalId: "appr-3", reply: git }), msg());
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(res.response?.status_code).toBe(200);
    expect(res.response?.headers).toEqual({ "content-type": { values: ["application/x-git-receive-pack-result"] } });
    expect(res.response?.body).toEqual(bytes);
  });

  it("pending -> REJECT carrying the core's reply", async () => {
    const res = await handle(fake({ outcome: "pending", reason: "no-approval", approvalId: "appr-2", reply: textReply }), msg());
    expect(res).toEqual(rejectOf(textReply));
  });

  it("a passthrough that reaches the injector -> REJECT internal (F88)", async () => {
    const res = await handle(fake({ outcome: "passthrough" }), msg());
    expect(res).toEqual(rejectOf(INTERNAL));
  });

  it("a rejected decide() -> REJECT internal (F88)", async () => {
    const res = await handle(fake(() => Promise.reject(new Error("boom"))), msg());
    expect(res).toEqual(rejectOf(INTERNAL));
  });

  it("a decide() that throws synchronously, or resolves an unknown outcome, -> REJECT internal", async () => {
    const throwing = {
      decide: (): Promise<BrokerVerdict> => {
        throw new Error("sync");
      },
    };
    expect(await handle(throwing, msg())).toEqual(rejectOf(INTERNAL));
    const odd = fake({ outcome: "allow" } as unknown as BrokerVerdict);
    expect(await handle(odd, msg())).toEqual(rejectOf(INTERNAL));
  });

  it("never returns CONTINUE except on inject", async () => {
    const verdicts: BrokerVerdict[] = [
      { outcome: "passthrough" },
      { outcome: "deny", reason: "body-too-large", reply: textReply },
      { outcome: "pending", reason: "pending", approvalId: "a", reply: jsonReply },
    ];
    for (const v of verdicts) expect((await handle(fake(v), msg())).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
  });

  it("the internal reply is the core's internalReply for the raw request, never the adapter's own (F103)", async () => {
    expect("INTERNAL_REPLY" in handlerModule).toBe(false);
    expect(INTERNAL).toMatchObject({ status: 403, contentType: "application/json" });
    const git = msg();
    git.request = { ...git.request, host: "github.com" };
    const res = await handle(fake({ outcome: "passthrough" }), git);
    const want = internalReply({ host: "github.com", method: "POST", requestTarget: "/repos/octo-org/widget/pulls" });
    expect(res).toEqual(rejectOf(want));
    expect(want.contentType).toBe("text/plain");
  });

  // CTO T3: a fault on a git POST leg must not bring back R1's bare 403 (git prints `RPC failed` and the agent never sees the
  // text). The handler hands internalReply the raw wire method and target, so the core renders the git-protocol reply.
  it.each([
    ["receive-pack", "/octo-org/widget.git/git-receive-pack", GIT_RECEIVE_PACK_RESULT],
    ["upload-pack", "/octo-org/widget.git/git-upload-pack", GIT_UPLOAD_PACK_RESULT],
  ] as const)("a fault on the git %s POST leg -> REJECT 200 with the core's git-protocol internal reply", async (_leg, url, type) => {
    const m = msg({ Host: { values: ["github.com"] } });
    m.context = { sni: "github.com", tunnel: { target: "github.com:443" } };
    m.request = { ...m.request, host: "github.com", url };
    const first = vendAgentText("internal", {}).split("\n")[0];
    for (const v of [fake(() => Promise.reject(new Error("boom"))), fake({ outcome: "passthrough" })]) {
      const res = await handle(v, m);
      expect(res).toEqual(rejectOf(internalReply({ host: "github.com", method: "POST", requestTarget: url })));
      expect(res.response?.status_code).toBe(200);
      expect(res.response?.headers).toEqual({ "content-type": { values: [type] } });
      const shown = gitShows(type, res.response?.body ?? new Uint8Array(0));
      expect(shown.some((l) => l.includes(first)), shown.join("\n")).toBe(true);
    }
  });

  it("a fault on github.com's GET info/refs leg stays the 403 text reply (not a git POST leg)", async () => {
    const m = msg({ Host: { values: ["github.com"] } });
    m.request = { ...m.request, method: "GET", host: "github.com", url: "/octo-org/widget.git/info/refs?service=git-receive-pack", body: undefined };
    const res = await handle(fake(() => Promise.reject(new Error("boom"))), m);
    expect(res.response?.status_code).toBe(403);
    expect(res.response?.headers).toEqual({ "content-type": { values: ["text/plain"] } });
    expect(res).toEqual(rejectOf(internalReply({ host: "github.com", method: "GET", requestTarget: "/octo-org/widget.git/info/refs?service=git-receive-pack" })));
  });

  it("a message with no request -> REJECT with the field-less internalReply on both the unknown-outcome and the catch paths", async () => {
    const bare: TransformRequestRequest = { context: null, request: null };
    const none = internalReply({});
    expect(none).toMatchObject({ status: 403, contentType: "text/plain" });
    expect(await handle(fake({ outcome: "passthrough" }), bare)).toEqual(rejectOf(none));
    expect(await handle(fake(() => Promise.reject(new Error("boom"))), bare)).toEqual(rejectOf(none));
  });

  it("a request whose wire fields are not strings -> REJECT with the field-less internalReply, never a throw (read defensively)", async () => {
    const odd = msg();
    odd.request = { ...odd.request, method: 7, url: { x: 1 }, host: null } as unknown as HttpRequest;
    const res = await handle(fake(() => Promise.reject(new Error("boom"))), odd);
    expect(res).toEqual(rejectOf(internalReply({})));
  });
});

// #11637 PR-3b2: the fault notice (F103), the empty-header-map refusal (CTO 2026-12-11 Q2) and no UNSPECIFIED (R4).
describe("handleTransformRequest, PR-3b2", () => {
  it("F103: the catch sends fault{op: handler-catch} (no error text) and still REJECTs internal", async () => {
    const faults: string[] = [];
    const res = await handle(fake(() => Promise.reject(new Error("secret path /repos/x"))), msg(), (op) => faults.push(op));
    expect(res).toEqual(rejectOf(INTERNAL));
    expect(faults).toEqual(["handler-catch"]);
  });

  // Review of PR #14745 (OBS-5): each of these means the core and the adapter disagree, so it must not refuse in silence.
  it.each([
    ["a passthrough", { outcome: "passthrough" }, "api.github.com"],
    ["an outcome the adapter does not know", { outcome: "allow" }, "api.github.com"],
    ["an inject for a host that is not bound", inject(), "example.test"],
  ])("%s -> REJECT internal and fault{op: reply-guard}", async (_n, verdict, host) => {
    const faults: string[] = [];
    const m = msg({ Host: { values: [host] } });
    m.context = { sni: host, tunnel: { target: `${host}:443` } };
    m.request = { ...m.request, host };
    const res = await handle(fake(verdict as BrokerVerdict), m, (op) => faults.push(op));
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(faults).toEqual(["reply-guard"]);
  });

  it("F103: a throwing fault sink changes no answer", async () => {
    const res = await handle(fake(() => Promise.reject(new Error("boom"))), msg(), () => {
      throw new Error("sink down");
    });
    expect(res).toEqual(rejectOf(INTERNAL));
  });

  it("no fault on a decided refusal or a normal inject", async () => {
    const faults: string[] = [];
    await handle(fake({ outcome: "deny", reason: "body-too-large", reply: textReply }), msg(), (op) => faults.push(op));
    await handle(fake(inject()), msg({ Accept: { values: ["*/*"] }, "Idempotency-Key": { values: ["k"] } }), (op) => faults.push(op));
    expect(faults).toEqual([]);
  });

  // PR-3e (CTO E7) moved Q2's refusal to the forward arm: an inject always carries the header the adapter writes, so its map
  // is never empty.
  it("an inject whose only header is a stripped one, or that has no header at all -> CONTINUE with the stand-in alone", async () => {
    const maps: Array<Record<string, { values: string[] }>> = [{}, { "Idempotency-Key": { values: ["k"] } }, { "Idempotency-Key": { values: ["k"] }, IDEMPOTENCY_KEY: { values: ["c"] } }];
    for (const headers of maps) {
      const faults: string[] = [];
      const res = await handle(fake(inject(["idempotency-key"])), msg(headers), (op) => faults.push(op));
      expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
      expect(res.modified_request?.headers).toEqual(API_AUTH);
      expect(faults).toEqual([]);
    }
  });

  it("R4: the adapter never emits UNSPECIFIED (0): every outcome, fault and malformed input is CONTINUE (1) or REJECT (2)", async () => {
    const verdicts: Array<BrokerVerdict | (() => Promise<BrokerVerdict>)> = [
      inject([]),
      inject(["idempotency-key"], "read"),
      inject(["idempotency-key"], "push-discovery"),
      inject(["idempotency-key"], "git-push"),
      { outcome: "passthrough" },
      forward(),
      { outcome: "deny", reason: "body-too-large", reply: textReply },
      { outcome: "pending", reason: "pending", approvalId: "a", reply: jsonReply },
      { outcome: "allow" } as unknown as BrokerVerdict,
      null as unknown as BrokerVerdict,
      () => Promise.reject(new Error("boom")),
    ];
    const msgs: TransformRequestRequest[] = [msg(), msg({ "Idempotency-Key": { values: ["k"] } }), msg({}), { context: null, request: null }];
    for (const v of verdicts) {
      for (const m of msgs) {
        const res = await handle(fake(v), m);
        expect([TransformAction.TRANSFORM_ACTION_CONTINUE, TransformAction.TRANSFORM_ACTION_REJECT]).toContain(res.action);
      }
    }
  });
});

describe("the credential's place on an inject (PR-3e; CTO E6, E7; Guard 1 rows 5, 7, 9, 10)", () => {
  const authKeys = (h: HttpRequest["headers"]) => Object.keys(h ?? {}).filter((k) => k.trim().toLowerCase().replace(/_/g, "-") === "authorization");

  it("replaces every Authorization the client sent, in any spelling, by one header spelled exactly `Authorization`", async () => {
    const forged = { Authorization: { values: ["token forged-stand-in", "Bearer x"] }, authorization: { values: [`Bearer ${STAND_IN}`] }, " AUTHORIZATION ": { values: ["Basic eA=="] } };
    const res = await handle(fake(inject([])), msg({ Host: { values: ["api.github.com"] }, ...forged }));
    expect(authKeys(res.modified_request?.headers)).toEqual(["Authorization"]);
    expect(res.modified_request?.headers).toEqual({ Host: { values: ["api.github.com"] }, ...API_AUTH });
  });

  it.each([
    ["api.github.com", "/repos/octo-org/widget/issues", API_AUTH],
    ["codeload.github.com", "/octo-org/widget/tar.gz/main", API_AUTH],
    ["github.com", "/octo-org/widget.git/info/refs?service=git-upload-pack", GIT_AUTH],
    ["GitHub.com:443", "/octo-org/widget.git/info/refs?service=git-upload-pack", GIT_AUTH],
  ])("%s gets its own credential form", async (host, url, auth) => {
    const m = msg({ Accept: { values: ["*/*"] } });
    m.request = { ...m.request, method: "GET", host, url, body: undefined };
    expect((await handle(fake(inject([], "read")), m)).modified_request?.headers).toEqual({ Accept: { values: ["*/*"] }, ...auth });
  });

  it("forwards owner and repo lowercased and every other byte of the target as sent", async () => {
    const m = msg();
    m.request = { ...m.request, method: "GET", url: "/repos/Acme/Widgets/contents/README.md?ref=Main", body: undefined };
    expect((await handle(fake(inject([], "read")), m)).modified_request?.url).toBe("/repos/acme/widgets/contents/README.md?ref=Main");
  });

  it("an inject verdict on a host that is no inject host -> REJECT internal, nothing forwarded", async () => {
    const m = msg();
    m.request = { ...m.request, host: "example.com" };
    const res = await handle(fake(inject([])), m);
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(res.modified_request).toBeUndefined();
  });
});

describe("a forward carries no credential (PR-3e; CTO E1, E4; Guard 1 rows 1, 11)", () => {
  const get = (headers: HttpRequest["headers"], url = "/repos/Other/Repo/issues?page=2"): TransformRequestRequest => {
    const m = msg(headers);
    m.request = { ...m.request, method: "GET", url, body: undefined };
    return m;
  };

  it("CONTINUE with modified_request: the client's Authorization gone, the target and every other field as sent", async () => {
    const m = get({ Host: { values: ["api.github.com"] }, Authorization: { values: [`token ${STAND_IN}`] }, Accept: { values: ["*/*"] } });
    expect(await handle(fake(forward()), m)).toEqual({
      action: TransformAction.TRANSFORM_ACTION_CONTINUE,
      modified_request: { ...m.request, headers: { Host: { values: ["api.github.com"] }, Accept: { values: ["*/*"] } }, body: new Uint8Array(0) },
    });
  });

  it.each([
    ["Authorization", "authorization", " AUTHORIZATION "],
    ["Proxy-Authorization", "proxy_authorization", "PROXY-AUTHORIZATION"],
    ["Cookie", "cookie", "COOKIE "],
    ["X-GitHub-OTP", "x_github_otp", "X-GITHUB_OTP"],
    ["Idempotency-Key", "idempotency_key", "IDEMPOTENCY-key"],
  ])("%s never leaves, whatever its spelling, its value or its count", async (...names) => {
    const sent = Object.fromEntries(names.map((n) => [n, { values: ["a token the agent typed", `Bearer ${STAND_IN}`] }]));
    const res = await handle(fake(forward()), get({ Accept: { values: ["*/*"] }, ...sent }));
    expect(res.modified_request?.headers).toEqual({ Accept: { values: ["*/*"] } });
  });

  it("an upload-pack POST forwards the bytes body() returned, read once", async () => {
    let returned: Uint8Array | null = null;
    const f = {
      decide: async (req: InterceptedRequest): Promise<BrokerVerdict> => {
        returned = (await req.body()).bytes;
        return forward();
      },
    };
    const m = msg({ "Content-Type": { values: ["application/x-git-upload-pack-request"] } });
    m.request = { ...m.request, url: "/other/repo.git/git-upload-pack", host: "github.com" };
    let reads = 0;
    Object.defineProperty(m.request, "body", { enumerable: true, get: () => (reads++, new TextEncoder().encode("0009done\n")) });
    const res = await handle(f, m);
    expect(res.modified_request?.body).toBe(returned);
    expect(Buffer.from(res.modified_request?.body ?? []).toString()).toBe("0009done\n");
    expect(reads).toBe(1);
  });

  // An answer whose header map holds no value keeps the headers of the request the injector already has (measured, CTO Q2), so
  // the client's Authorization would go on: refused, with its own fault.
  it.each<[string, HttpRequest["headers"]]>([
    ["no header at all", {}],
    ["only stripped headers", { Authorization: { values: [`token ${STAND_IN}`] }, Cookie: { values: ["a=b"] } }],
    ["a kept header without a value", { Authorization: { values: ["token x"] }, Accept: { values: [] } }],
  ])("%s -> REJECT internal with the header-strip-empty fault", async (_n, headers) => {
    const faults: string[] = [];
    const m = get(headers);
    const res = await handle(fake(forward()), m, (op) => faults.push(op));
    expect(res).toEqual(rejectOf(internalReply({ host: "api.github.com", method: "GET", requestTarget: "/repos/Other/Repo/issues?page=2" })));
    expect(faults).toEqual(["header-strip-empty"]);
  });
});

// #14892 PR 4, Guard 2: what GitHub gets is the text the hook wrote, never the client's.
describe("a GraphQL read", () => {
  const NEW = new TextEncoder().encode('{"query":"{ synthesized }"}');
  const graphql = (body: Uint8Array): BrokerVerdict => ({ outcome: "inject", class: "graphql", approvalId: null, stripHeaders: ["idempotency-key"], body });
  const graphqlMsg = (): TransformRequestRequest => {
    const m = msg({ Host: { values: ["api.github.com"] }, "Content-Length": { values: ["2"] } });
    return { ...m, request: { ...m.request, url: "/graphql" } };
  };

  it("forwards the verdict's body, and returns it beside the reply for the guard", async () => {
    const { res, graphqlBody } = await handleTransformRequest(fake(graphql(NEW)), graphqlMsg(), STAND_IN);
    expect(res).toMatchObject({ action: TransformAction.TRANSFORM_ACTION_CONTINUE, modified_request: { url: "/graphql", headers: API_AUTH } });
    expect(res.modified_request?.body).toEqual(NEW);
    expect(graphqlBody).toEqual(NEW);
  });

  it("an empty body is refused: iron-proxy would keep the client's", async () => {
    const faults: string[] = [];
    const { res, graphqlBody } = await handleTransformRequest(fake(graphql(new Uint8Array(0))), graphqlMsg(), STAND_IN, (op) => faults.push(op));
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(graphqlBody).toBeNull();
    expect(faults).toEqual(["reply-guard"]);
  });

  it.each<[string, BrokerVerdict]>([["a write", inject()], ["a read", inject([], "read")], ["a forward", forward()], ["a refusal", { outcome: "deny", reason: "graphql-refused", reply: jsonReply }]])("%s has no body for the guard", async (_what, verdict) => {
    expect((await handleTransformRequest(fake(verdict), msg({ Host: { values: ["api.github.com"] }, Accept: { values: ["*/*"] } }), STAND_IN)).graphqlBody).toBeNull();
  });
});
