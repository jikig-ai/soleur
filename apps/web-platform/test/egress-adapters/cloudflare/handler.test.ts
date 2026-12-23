import { describe, expect, it } from "vitest";

import { VEND_BODY_CAP_BYTES, type BrokerVerdict } from "@/server/credential-broker/intercept";
import {
  CLOUDFLARE_CAPABILITIES,
  cloudflareReplyToResponse,
  handleCloudflareOutboundRequest,
} from "@/server/egress-adapters/cloudflare/handler";
import { fromCloudflareOutboundRequest } from "@/server/egress-adapters/cloudflare/translate";

describe("Cloudflare outbound HTTPS adapter", () => {
  it("declares sni=true, connect=false, duplicateHeaders=false", () => {
    expect(CLOUDFLARE_CAPABILITIES).toEqual({ connect: false, sni: true, duplicateHeaders: false });
  });

  it("reads at most VEND_BODY_CAP_BYTES + 1 bytes and memoizes body()", async () => {
    const oversized = new Uint8Array(VEND_BODY_CAP_BYTES + 64);
    oversized.fill(0x61);
    const req = new Request("https://api.github.com/repos/acme/widgets/issues", {
      method: "POST",
      body: oversized,
      headers: { "content-type": "application/json" },
    });
    const translated = fromCloudflareOutboundRequest({ request: req, sni: "api.github.com" });
    const first = await translated.body();
    const second = await translated.body();
    expect(first).toBe(second);
    expect(first.bytes.byteLength).toBe(VEND_BODY_CAP_BYTES + 1);
    expect(first.complete).toBe(false);
  });

  it("synthesizes Host from URL authority when absent on Fetch Headers", () => {
    const req = new Request("https://api.github.com/repos/acme/widgets", { method: "GET" });
    const translated = fromCloudflareOutboundRequest({ request: req, sni: "api.github.com" });
    expect(translated.host).toBe("api.github.com");
    expect(translated.requestTarget).toBe("/repos/acme/widgets");
    expect(translated.headers.some(([k, v]) => k.toLowerCase() === "host" && v === "api.github.com")).toBe(true);
  });

  it("strips stripHeaders on inject and emits handler-catch on rejected decide()", async () => {
    const req = new Request("https://api.github.com/repos/acme/widgets", {
      method: "GET",
      headers: { "x-custom": "keep", "idempotency-key": "drop-me" },
    });
    const decision = await handleCloudflareOutboundRequest(
      {
        async decide(): Promise<BrokerVerdict> {
          return { outcome: "inject", class: "read", approvalId: null, stripHeaders: ["idempotency-key"] };
        },
      },
      { request: req, sni: "api.github.com" },
    );
    expect(decision.action).toBe("inject");
    if (decision.action === "inject") {
      expect(decision.forwardedHeaders.some(([k]) => k.toLowerCase() === "idempotency-key")).toBe(false);
      expect(decision.forwardedHeaders.some(([k, v]) => k.toLowerCase() === "x-custom" && v === "keep")).toBe(true);
    }

    const faults: string[] = [];
    const failed = await handleCloudflareOutboundRequest(
      {
        async decide() {
          throw new Error("boom");
        },
      },
      { request: new Request("https://github.com/acme/widgets.git/git-receive-pack", { method: "POST", body: "0000" }), sni: "github.com" },
      (op) => faults.push(op),
    );
    expect(faults).toEqual(["handler-catch"]);
    expect(failed.action).toBe("reject");
    if (failed.action === "reject") {
      // CTO T3: fault on git-receive-pack renders the core's git-protocol reply, not a bare 403.
      expect(failed.reply.contentType).toBe("application/x-git-receive-pack-result");
      expect(cloudflareReplyToResponse(failed.reply).headers.get("content-type")).toBe("application/x-git-receive-pack-result");
    }
  });
});
