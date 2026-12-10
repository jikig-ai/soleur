// #11637 PR-3b1 (F67, F88, F98, F103; CTO R1, R8): a decoded TransformRequestRequest -> TransformRequestResponse, over a fake
// interceptor (any object with `decide`), so nothing here depends on the real core's decisions. inject -> CONTINUE (a write
// always with a modified_request carrying the body() bytes; a read only when a stripped header is present); deny and pending ->
// REJECT with the core's reply, text or git-protocol bytes; a passthrough at the injector, a
// rejected or throwing decide(), or an unknown outcome -> REJECT with the core's internal reply for `request.host` (F103: the
// adapter renders no reply of its own).
import { describe, expect, it, vi } from "vitest";

import type { BrokerReply, BrokerVerdict, InjectClass, InterceptedRequest } from "@/server/credential-broker/intercept-contract";
import { internalReply } from "@/server/credential-broker/intercept";
import * as handlerModule from "@/server/egress-adapters/iron-proxy/handler";
import { handleTransformRequest, IRON_PROXY_CAPABILITIES } from "@/server/egress-adapters/iron-proxy/handler";
import { TransformAction, type HttpRequest, type TransformRequestRequest } from "@/server/egress-adapters/iron-proxy/types";

const BODY = new Uint8Array([0x7b, 0x7d]);
/** The core's internal reply for the test message's host (F103). */
const INTERNAL = internalReply("api.github.com");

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

const inject = (stripHeaders: readonly string[] = ["idempotency-key"], cls: InjectClass = "rest"): BrokerVerdict => ({
  outcome: "inject",
  class: cls,
  approvalId: cls === "rest" || cls === "git-push" ? "appr-1" : null,
  stripHeaders,
});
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
  it("declares CONNECT, SNI and duplicate headers, frozen (F84)", () => {
    expect(IRON_PROXY_CAPABILITIES).toEqual({ connect: true, sni: true, duplicateHeaders: true });
    expect(Object.isFrozen(IRON_PROXY_CAPABILITIES)).toBe(true);
  });
});

describe("handleTransformRequest", () => {
  it("hands decide() the translated request", async () => {
    const f = fake(inject([]));
    await handleTransformRequest(f, msg());
    expect(f.decide).toHaveBeenCalledTimes(1);
    expect(f.seen[0]).toMatchObject({ method: "POST", host: "api.github.com", connectTarget: "api.github.com:443", sni: "api.github.com", requestTarget: "/repos/octo-org/widget/pulls" });
  });

  it("a read inject (read, push-discovery) with no stripped header present -> CONTINUE with no modified_request", async () => {
    for (const cls of ["read", "push-discovery"] as const) {
      for (const strip of [[], ["idempotency-key"]]) {
        const res = await handleTransformRequest(fake(inject(strip, cls)), msg({ Host: { values: ["api.github.com"] }, Accept: { values: ["*/*"] } }));
        expect(res).toEqual({ action: TransformAction.TRANSFORM_ACTION_CONTINUE });
        expect("modified_request" in res).toBe(false);
      }
    }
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
      const res = await handleTransformRequest(f, m);
      expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
      expect(res.modified_request).toEqual({
        method: "POST",
        url: "/repos/octo-org/widget/pulls",
        host: "api.github.com",
        remote_addr: "10.0.0.2:41000",
        headers: { Host: { values: ["api.github.com"] }, Accept: { values: ["*/*"] } },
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
    const res = await handleTransformRequest(fake(inject(["Idempotency-Key"])), m);
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_CONTINUE);
    expect(res.modified_request).toEqual({ ...m.request, headers: { Host: { values: ["api.github.com"] }, Accept: { values: ["application/json"] } } });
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
    const m = msg({ "Idempotency-Key": { values: ["k"] } });
    let reads = 0;
    Object.defineProperty(m.request, "body", { enumerable: true, get: () => new Uint8Array([++reads]) });
    const res = await handleTransformRequest(f, m);
    expect(returned).toEqual(new Uint8Array([1]));
    expect(res.modified_request?.body).toBe(returned);
    expect(reads).toBe(1);
  });

  it("deny -> REJECT carrying the core's reply (status, content type, body)", async () => {
    const res = await handleTransformRequest(fake({ outcome: "deny", reason: "graphql-refused", reply: jsonReply }), msg());
    expect(res).toEqual(rejectOf(jsonReply));
  });

  it("a git-protocol reply (CTO R1) -> REJECT with its status, content type and exactly its bytes", async () => {
    const bytes = new Uint8Array([0x30, 0x30, 0x30, 0x39, 0x02, 0x68, 0x69, 0xe2, 0x80, 0xa6, 0x30, 0x30, 0x30, 0x30]);
    const git: BrokerReply = { status: 200, contentType: "application/x-git-receive-pack-result", body: bytes };
    const res = await handleTransformRequest(fake({ outcome: "pending", reason: "no-approval", approvalId: "appr-3", reply: git }), msg());
    expect(res.action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
    expect(res.response?.status_code).toBe(200);
    expect(res.response?.headers).toEqual({ "content-type": { values: ["application/x-git-receive-pack-result"] } });
    expect(res.response?.body).toEqual(bytes);
  });

  it("pending -> REJECT carrying the core's reply", async () => {
    const res = await handleTransformRequest(fake({ outcome: "pending", reason: "no-approval", approvalId: "appr-2", reply: textReply }), msg());
    expect(res).toEqual(rejectOf(textReply));
  });

  it("a passthrough that reaches the injector -> REJECT internal (F88)", async () => {
    const res = await handleTransformRequest(fake({ outcome: "passthrough" }), msg());
    expect(res).toEqual(rejectOf(INTERNAL));
  });

  it("a rejected decide() -> REJECT internal (F88)", async () => {
    const res = await handleTransformRequest(fake(() => Promise.reject(new Error("boom"))), msg());
    expect(res).toEqual(rejectOf(INTERNAL));
  });

  it("a decide() that throws synchronously, or resolves an unknown outcome, -> REJECT internal", async () => {
    const throwing = {
      decide: (): Promise<BrokerVerdict> => {
        throw new Error("sync");
      },
    };
    expect(await handleTransformRequest(throwing, msg())).toEqual(rejectOf(INTERNAL));
    const odd = fake({ outcome: "allow" } as unknown as BrokerVerdict);
    expect(await handleTransformRequest(odd, msg())).toEqual(rejectOf(INTERNAL));
  });

  it("never returns CONTINUE except on inject", async () => {
    const verdicts: BrokerVerdict[] = [
      { outcome: "passthrough" },
      { outcome: "deny", reason: "body-too-large", reply: textReply },
      { outcome: "pending", reason: "pending", approvalId: "a", reply: jsonReply },
    ];
    for (const v of verdicts) expect((await handleTransformRequest(fake(v), msg())).action).toBe(TransformAction.TRANSFORM_ACTION_REJECT);
  });

  it("the internal reply is the core's internalReply(request.host), never the adapter's own (F103)", async () => {
    expect("INTERNAL_REPLY" in handlerModule).toBe(false);
    expect(INTERNAL).toMatchObject({ status: 403, contentType: "application/json" });
    const git = msg();
    git.request = { ...git.request, host: "github.com" };
    const res = await handleTransformRequest(fake({ outcome: "passthrough" }), git);
    expect(res).toEqual(rejectOf(internalReply("github.com")));
    expect(internalReply("github.com").contentType).toBe("text/plain");
  });

  it("a message with no request -> REJECT with internalReply(\"\") on both the unknown-outcome and the catch paths", async () => {
    const bare: TransformRequestRequest = { context: null, request: null };
    expect(await handleTransformRequest(fake({ outcome: "passthrough" }), bare)).toEqual(rejectOf(internalReply("")));
    expect(await handleTransformRequest(fake(() => Promise.reject(new Error("boom"))), bare)).toEqual(rejectOf(internalReply("")));
  });
});
