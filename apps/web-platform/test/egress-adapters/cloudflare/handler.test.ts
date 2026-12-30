import { describe, expect, it } from "vitest";

import { VEND_BODY_CAP_BYTES, type BrokerVerdict } from "@/server/credential-broker/intercept";
import {
  CLOUDFLARE_CAPABILITIES,
  cloudflareReplyToResponse,
  handleCloudflareOutboundRequest,
} from "@/server/egress-adapters/cloudflare/handler";
import { fromCloudflareOutboundRequest } from "@/server/egress-adapters/cloudflare/translate";

describe("Cloudflare outbound HTTPS adapter", () => {
  it("declares frozen sni=true, connect=false, duplicateHeaders=false", () => {
    expect(CLOUDFLARE_CAPABILITIES).toEqual({ connect: false, sni: true, duplicateHeaders: false });
    expect(Object.isFrozen(CLOUDFLARE_CAPABILITIES)).toBe(true);
  });

  it("reads exact cap as complete, cap + 1 as incomplete, cancels early, and memoizes body()", async () => {
    const exact = new Uint8Array(VEND_BODY_CAP_BYTES);
    exact.fill(0x41);
    const exactReq = new Request("https://api.github.com/repos/acme/widgets/issues", { method: "POST", body: exact });
    const exactTranslated = fromCloudflareOutboundRequest({ request: exactReq, sni: "api.github.com" });
    const exactRead = await exactTranslated.body();
    expect(exactRead.bytes.byteLength).toBe(VEND_BODY_CAP_BYTES);
    expect(exactRead.complete).toBe(true);

    let cancelled = false;
    let chunksPulled = 0;
    const capPlusOneStream = new ReadableStream<Uint8Array>({
      pull(controller) {
        chunksPulled++;
        if (chunksPulled === 1) {
          controller.enqueue(new Uint8Array(VEND_BODY_CAP_BYTES + 1).fill(0x61));
        } else {
          // Should never be reached once cap + 1 bytes arrived.
          controller.enqueue(new Uint8Array(16).fill(0x62));
          controller.close();
        }
      },
      cancel() {
        cancelled = true;
      },
    });
    const overReq = new Request("https://api.github.com/repos/acme/widgets/issues", { method: "POST" });
    Object.defineProperty(overReq, "body", { configurable: true, get: () => capPlusOneStream });
    const overTranslated = fromCloudflareOutboundRequest({ request: overReq, sni: "api.github.com" });
    const [first, second] = await Promise.all([overTranslated.body(), overTranslated.body()]);
    expect(first).toBe(second);
    expect(first.bytes.byteLength).toBe(VEND_BODY_CAP_BYTES + 1);
    expect(first.complete).toBe(false);
    expect(cancelled).toBe(true);
    expect(chunksPulled).toBe(1);

    // Null body on GET returns empty complete buffer.
    const emptyTranslated = fromCloudflareOutboundRequest({
      request: new Request("https://api.github.com/repos/acme/widgets", { method: "GET" }),
      sni: "",
    });
    expect(emptyTranslated.sni).toBeNull();
    const emptyBody = await emptyTranslated.body();
    expect(emptyBody.bytes.byteLength).toBe(0);
    expect(emptyBody.complete).toBe(true);
  });

  it("synthesizes Host when absent and preserves existing lowercase host without duplicating", () => {
    const req = new Request("https://api.github.com/repos/acme/widgets?page=2", { method: "GET" });
    const translated = fromCloudflareOutboundRequest({ request: req, sni: "api.github.com" });
    expect(translated.host).toBe("api.github.com");
    expect(translated.requestTarget).toBe("/repos/acme/widgets?page=2");
    expect(translated.headers.filter(([k]) => k.toLowerCase() === "host")).toEqual([["Host", "api.github.com"]]);

    const withHost = new Request("https://api.github.com/repos/acme/widgets", {
      method: "GET",
      headers: { host: "api.github.com" },
    });
    const translatedWithHost = fromCloudflareOutboundRequest({ request: withHost, sni: "api.github.com" });
    expect(translatedWithHost.headers.filter(([k]) => k.toLowerCase() === "host")).toEqual([["host", "api.github.com"]]);
  });

  it("passthrough returns original request untouched without reading body", async () => {
    let bodyAccessed = false;
    const req = new Request("https://example.invalid/upload", { method: "POST" });
    Object.defineProperty(req, "body", {
      configurable: true,
      get() {
        bodyAccessed = true;
        return null;
      },
    });
    const decision = await handleCloudflareOutboundRequest(
      {
        async decide(): Promise<BrokerVerdict> {
          return { outcome: "passthrough" };
        },
      },
      { request: req, sni: "example.invalid" },
    );
    expect(decision.action).toBe("passthrough");
    expect(bodyAccessed).toBe(false);
    if (decision.action === "passthrough") {
      expect(decision.request).toBe(req);
    }
  });

  it("inject strips normalized stripHeaders, preserves POST body bytes with single read, and sets redirect=error", async () => {
    let bodyGetterCalls = 0;
    const payload = new TextEncoder().encode('{"title":"hello"}');
    const req = new Request("https://api.github.com/repos/acme/widgets/issues", {
      method: "POST",
      headers: { "x-custom": "keep", "Idempotency_Key": "drop-me", "content-type": "application/json" },
    });
    Object.defineProperty(req, "body", {
      configurable: true,
      get() {
        bodyGetterCalls++;
        return new ReadableStream<Uint8Array>({
          start(controller) {
            controller.enqueue(payload);
            controller.close();
          },
        });
      },
    });

    const decision = await handleCloudflareOutboundRequest(
      {
        async decide(intercepted): Promise<BrokerVerdict> {
          const scanned = await intercepted.body();
          expect(scanned.bytes).toEqual(payload);
          return { outcome: "inject", class: "rest", approvalId: "appr-1", stripHeaders: ["idempotency-key"] };
        },
      },
      { request: req, sni: "api.github.com" },
    );
    expect(bodyGetterCalls).toBe(1);
    expect(decision.action).toBe("inject");
    if (decision.action === "inject") {
      expect(decision.class).toBe("rest");
      expect(decision.approvalId).toBe("appr-1");
      expect(decision.request.redirect).toBe("error");
      expect(decision.request.headers.get("idempotency_key")).toBeNull();
      expect(decision.request.headers.get("idempotency-key")).toBeNull();
      expect(decision.request.headers.get("x-custom")).toBe("keep");
      expect(new Uint8Array(await decision.request.arrayBuffer())).toEqual(payload);
    }
  });

  describe("a GraphQL read (#14892 PR 4, Guard 2)", () => {
    const NEW = '{"query":"{ synthesized }"}';
    const send = async (body: string, url = "https://api.github.com/graphql") => {
      const faults: string[] = [];
      const decision = await handleCloudflareOutboundRequest(
        { decide: async (): Promise<BrokerVerdict> => ({ outcome: "inject", class: "graphql", approvalId: null, stripHeaders: [], body: new TextEncoder().encode(body) }) },
        { request: new Request(url, { method: "POST", headers: { "content-type": "application/json", "content-length": "9999" }, body: '{"query":"{ viewer { login } }"}' }), sni: "api.github.com" },
        (op) => faults.push(op),
      );
      return { decision, faults };
    };

    it("goes on with the verdict's body and without the client's length", async () => {
      const { decision, faults } = await send(NEW);
      expect(faults).toEqual([]);
      if (decision.action !== "inject") throw new Error(decision.action);
      expect(decision.class).toBe("graphql");
      expect(decision.request.headers.get("content-length")).toBeNull();
      expect(await decision.request.text()).toBe(NEW);
    });

    it.each([
      ["an empty body", "", undefined],
      ["a REST address", NEW, "https://api.github.com/repos/acme/widgets/pulls"],
      ["another spelling of the address", NEW, "https://api.github.com/graphql?x=1"],
      ["another host", NEW, "https://github.com/graphql"],
    ])("%s is refused", async (_what, body, url) => {
      const { decision, faults } = await send(body, url);
      expect(decision.action).toBe("reject");
      expect(faults).toEqual(["unsafe-inject"]);
    });
  });

  it.each([
    ...["/graphql", "/graphql?x=1", "/%67raphQL/", "//graphql", "/%2Fgraphql", "/graphql%2F", "/graphql%20", "/graphql%3Fx"].map((path) => `api.github.com${path}`),
    "api.github.com./graphql",
  ])("the client's own body never goes to %s (#14892)", async (address) => {
    const faults: string[] = [];
    const decision = await handleCloudflareOutboundRequest(
      { decide: async (): Promise<BrokerVerdict> => ({ outcome: "inject", class: "rest", approvalId: null, stripHeaders: [] }) },
      { request: new Request(`https://${address}`, { method: "POST", body: '{"query":"{ viewer { login } }"}' }), sni: "api.github.com" },
      (op) => faults.push(op),
    );
    expect(decision.action).toBe("reject");
    expect(faults).toEqual(["unsafe-inject"]);
  });

  it("fails closed with unsafe-inject on non-HTTPS, userinfo URLs, or incomplete over-cap bodies", async () => {
    const injectInterceptor = {
      async decide(): Promise<BrokerVerdict> {
        return { outcome: "inject", class: "read", approvalId: null, stripHeaders: [] };
      },
    };

    const httpFaults: string[] = [];
    const httpDecision = await handleCloudflareOutboundRequest(
      injectInterceptor,
      { request: new Request("http://api.github.com/repos/acme/widgets", { method: "GET" }), sni: "api.github.com" },
      (op) => httpFaults.push(op),
    );
    expect(httpFaults).toEqual(["unsafe-inject"]);
    expect(httpDecision.action).toBe("reject");
    if (httpDecision.action === "reject") {
      expect(httpDecision.response.headers.get("cache-control")).toBe("no-store");
    }

    const userinfoFaults: string[] = [];
    const userinfoReq = { url: "https://user:pass@api.github.com/repos/acme/widgets", method: "GET", headers: new Headers(), body: null } as unknown as Request;
    const userinfoDecision = await handleCloudflareOutboundRequest(
      injectInterceptor,
      { request: userinfoReq, sni: "api.github.com" },
      (op) => userinfoFaults.push(op),
    );
    expect(userinfoFaults).toEqual(["unsafe-inject"]);
    expect(userinfoDecision.action).toBe("reject");

    const overCapFaults: string[] = [];
    const overCapDecision = await handleCloudflareOutboundRequest(
      injectInterceptor,
      {
        request: new Request("https://api.github.com/repos/acme/widgets/issues", {
          method: "POST",
          body: new Uint8Array(VEND_BODY_CAP_BYTES + 1).fill(0x78),
        }),
        sni: "api.github.com",
      },
      (op) => overCapFaults.push(op),
    );
    expect(overCapFaults).toEqual(["unsafe-inject"]);
    expect(overCapDecision.action).toBe("reject");
  });

  // PR-3e (CTO O5): this adapter has no production importer and no forward arm yet, so it refuses one by name.
  it("a forward verdict -> reject with the unsupported-outcome fault: nothing is sent", async () => {
    const faults: string[] = [];
    const decision = await handleCloudflareOutboundRequest(
      {
        async decide(): Promise<BrokerVerdict> {
          return { outcome: "forward", stripHeaders: ["authorization"] };
        },
      },
      { request: new Request("https://api.github.com/repos/other/repo", { method: "GET", headers: { Authorization: "token x" } }), sni: "api.github.com" },
      (op) => faults.push(op),
    );
    expect(faults).toEqual(["unsupported-outcome"]);
    expect(decision.action).toBe("reject");
    if (decision.action === "reject") {
      expect(decision.outcome).toBe("deny");
      expect(decision.response.status).toBe(403);
    }
  });

  it("renders deny/pending responses with no-store, handles unsupported-outcome, handler-catch, and throwing fault sinks", async () => {
    const gitBytes = new Uint8Array([0x30, 0x30, 0x30, 0x30]);
    const pendingDecision = await handleCloudflareOutboundRequest(
      {
        async decide(): Promise<BrokerVerdict> {
          return {
            outcome: "pending",
            reason: "pending",
            approvalId: "appr-2",
            reply: { status: 200, contentType: "application/x-git-receive-pack-result", body: gitBytes },
          };
        },
      },
      { request: new Request("https://github.com/acme/widgets.git/git-receive-pack", { method: "POST", body: "0000" }), sni: "github.com" },
    );
    expect(pendingDecision.action).toBe("reject");
    if (pendingDecision.action === "reject") {
      expect(pendingDecision.outcome).toBe("pending");
      expect(pendingDecision.response.status).toBe(200);
      expect(pendingDecision.response.headers.get("content-type")).toBe("application/x-git-receive-pack-result");
      expect(pendingDecision.response.headers.get("cache-control")).toBe("no-store");
      expect(new Uint8Array(await pendingDecision.response.arrayBuffer())).toEqual(gitBytes);
    }

    const unknownFaults: string[] = [];
    const unknownDecision = await handleCloudflareOutboundRequest(
      {
        async decide() {
          return { outcome: "surprise" } as unknown as BrokerVerdict;
        },
      },
      { request: new Request("https://api.github.com/repos/acme/widgets", { method: "GET" }), sni: "api.github.com" },
      (op) => {
        unknownFaults.push(op);
        throw new Error("fault sink crashed");
      },
    );
    expect(unknownFaults).toEqual(["unsupported-outcome"]);
    expect(unknownDecision.action).toBe("reject");
    if (unknownDecision.action === "reject") {
      expect(unknownDecision.response.headers.get("cache-control")).toBe("no-store");
    }

    const catchFaults: string[] = [];
    const failed = await handleCloudflareOutboundRequest(
      {
        async decide() {
          throw new Error("boom");
        },
      },
      { request: new Request("https://github.com/acme/widgets.git/git-receive-pack", { method: "POST", body: "0000" }), sni: "github.com" },
      (op) => catchFaults.push(op),
    );
    expect(catchFaults).toEqual(["handler-catch"]);
    expect(failed.action).toBe("reject");
    if (failed.action === "reject") {
      // CTO T3: fault on git-receive-pack renders the core's git-protocol reply, not a bare 403.
      expect(failed.response.headers.get("content-type")).toBe("application/x-git-receive-pack-result");
      expect(failed.response.headers.get("cache-control")).toBe("no-store");
    }

    const directResp = cloudflareReplyToResponse({ status: 403, contentType: "text/plain", body: "denied\n" });
    expect(directResp.status).toBe(403);
    expect(directResp.headers.get("cache-control")).toBe("no-store");
    expect(await directResp.text()).toBe("denied\n");
  });
});
