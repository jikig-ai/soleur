// #11637 PR-3b1 (F67, F71, F98): iron-proxy's decoded TransformRequestRequest -> the core's InterceptedRequest. Raw: the
// request-target is the wire `url` byte for byte (never a URL parser), duplicates and order of header values are kept, and
// `body()` is memoized with `complete` false only past the cap (the hook receives at most cap + 1 bytes).
import { describe, expect, it } from "vitest";

import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits";
import { fromTransformRequest } from "@/server/egress-adapters/iron-proxy/translate";
import type { HttpRequest, TransformRequestRequest } from "@/server/egress-adapters/iron-proxy/types";

function msg(request: Partial<HttpRequest> = {}, context: TransformRequestRequest["context"] = { sni: "api.github.com", tunnel: { target: "api.github.com:443" } }): TransformRequestRequest {
  return {
    context,
    request: {
      method: "GET",
      url: "/repos/octo-org/widget",
      host: "api.github.com",
      headers: { Host: { values: ["api.github.com"] }, Accept: { values: ["application/json"] } },
      body: new Uint8Array(0),
      remote_addr: "10.0.0.2:41000",
      ...request,
    },
  };
}

describe("fromTransformRequest", () => {
  it("maps request.host, context.tunnel.target and context.sni; the method as sent", async () => {
    const r = fromTransformRequest(msg({ method: "Post" }));
    expect(r.method).toBe("Post");
    expect(r.host).toBe("api.github.com");
    expect(r.connectTarget).toBe("api.github.com:443");
    expect(r.sni).toBe("api.github.com");
  });

  it("reads an absent or empty tunnel target and SNI as null (proto3 sends empty strings)", () => {
    expect(fromTransformRequest(msg({}, { sni: "", tunnel: { target: "" } }))).toMatchObject({ connectTarget: null, sni: null });
    expect(fromTransformRequest(msg({}, { sni: "", tunnel: null }))).toMatchObject({ connectTarget: null, sni: null });
    expect(fromTransformRequest(msg({}, null))).toMatchObject({ connectTarget: null, sni: null });
    expect(fromTransformRequest({ request: msg().request })).toMatchObject({ connectTarget: null, sni: null });
  });

  it("keeps the url byte for byte as the request-target: no parsing, no cleaning, no split folding", () => {
    for (const url of [
      "/repos/octo-org/widget?per_page=1&_method=PATCH",
      "/repos/octo-org/widget/../../victim/r",
      "/repos/octo-org/%2e%2e/x",
      "//evil.example/x",
      "/a\\b",
      "/a;b#frag",
      "https://api.github.com/repos/octo-org/widget",
      "*",
      "",
    ]) {
      expect(fromTransformRequest(msg({ url })).requestTarget).toBe(url);
    }
  });

  it("turns the header map into [name, value] pairs, one per value, names as sent, order kept", () => {
    const r = fromTransformRequest(
      msg({
        headers: {
          Host: { values: ["api.github.com", "evil.example"] },
          "X-Http-Method-Override": { values: ["PATCH"] },
          "Content-Type": { values: ["application/json", "text/plain"] },
          Empty: { values: [] },
          Missing: {},
        },
      }),
    );
    expect(r.headers).toEqual([
      ["Host", "api.github.com"],
      ["Host", "evil.example"],
      ["X-Http-Method-Override", "PATCH"],
      ["Content-Type", "application/json"],
      ["Content-Type", "text/plain"],
    ]);
  });

  it("tolerates a message with no request or no header map (the core then refuses on the empty names)", async () => {
    const bare = fromTransformRequest({});
    expect(bare).toMatchObject({ method: "", host: "", connectTarget: null, sni: null, requestTarget: "", headers: [] });
    await expect(bare.body()).resolves.toEqual({ bytes: new Uint8Array(0), complete: true });
    // G8: no header map but a non-empty request.host -> only the synthesized Host.
    expect(fromTransformRequest(msg({ headers: undefined })).headers).toEqual([["Host", "api.github.com"]]);
    expect(fromTransformRequest(msg({ headers: undefined, host: "" })).headers).toEqual([]);
  });

  it("body() resolves the bytes with complete = true up to and including the cap", async () => {
    const atCap = new Uint8Array(VEND_BODY_CAP_BYTES);
    const r = await fromTransformRequest(msg({ body: atCap })).body();
    expect(r.complete).toBe(true);
    expect(r.bytes.length).toBe(VEND_BODY_CAP_BYTES);
    expect(await fromTransformRequest(msg({ body: new Uint8Array([1, 2, 3]) })).body()).toEqual({ bytes: new Uint8Array([1, 2, 3]), complete: true });
  });

  it("body() reports complete = false at cap + 1 (the hook's receive cap, F71)", async () => {
    const r = await fromTransformRequest(msg({ body: new Uint8Array(VEND_BODY_CAP_BYTES + 1) })).body();
    expect(r.complete).toBe(false);
  });

  it("body() is memoized and lazy: the wire body is read once, and only when body() is called (F98)", async () => {
    let reads = 0;
    const bytes = new Uint8Array([7, 8, 9]);
    const request = { ...msg().request } as HttpRequest;
    Object.defineProperty(request, "body", {
      get() {
        reads++;
        return reads === 1 ? bytes : new Uint8Array([0xff]);
      },
    });
    const r = fromTransformRequest({ context: msg().context, request });
    expect(reads).toBe(0);
    const a = await r.body();
    const b = await r.body();
    expect(reads).toBe(1);
    expect(b).toBe(a);
    expect(a.bytes).toBe(bytes);
  });

  // G8 (CTO 2026-12-10; Phase 1.5 Q5: iron-proxy never puts Host in the header map, HTTP/1.1 or HTTP/2).
  describe("G8: Host synthesized from request.host only when the map has no host key", () => {
    it("synthesized: no host key in any case and a non-empty request.host -> one [\"Host\", request.host] appended", () => {
      const r = fromTransformRequest(msg({ headers: { Accept: { values: ["application/json"] }, "User-Agent": { values: ["git/2.47.0"] } } }));
      expect(r.headers).toEqual([
        ["Accept", "application/json"],
        ["User-Agent", "git/2.47.0"],
        ["Host", "api.github.com"],
      ]);
      expect(Object.isFrozen(r.headers)).toBe(true);
      expect(Object.isFrozen(r.headers[2])).toBe(true);
    });

    it("synthesizes request.host as sent (the core normalizes and binds it, never this adapter)", () => {
      expect(fromTransformRequest(msg({ host: "API.GitHub.com.", headers: {} })).headers).toEqual([["Host", "API.GitHub.com."]]);
    });

    it("present-unchanged: a host key in any case is kept as sent and never duplicated or replaced", () => {
      for (const name of ["Host", "host", "HOST", "hOsT"]) {
        const r = fromTransformRequest(msg({ headers: { [name]: { values: ["evil.example"] }, Accept: { values: ["*/*"] } } }));
        expect(r.headers, name).toEqual([
          [name, "evil.example"],
          ["Accept", "*/*"],
        ]);
      }
      // Two values stay two values (the core refuses a duplicate Host; duplicateHeaders stays true).
      const two = fromTransformRequest(msg({ headers: { host: { values: ["api.github.com", "api.github.com"] } } }));
      expect(two.headers).toEqual([
        ["host", "api.github.com"],
        ["host", "api.github.com"],
      ]);
    });

    it("a host key with no values still counts as present: nothing is synthesized (refuses more)", () => {
      expect(fromTransformRequest(msg({ headers: { Host: { values: [] }, Accept: { values: ["*/*"] } } })).headers).toEqual([["Accept", "*/*"]]);
      expect(fromTransformRequest(msg({ headers: { host: {} } })).headers).toEqual([]);
    });

    it("empty-host: an empty or absent request.host synthesizes nothing", () => {
      expect(fromTransformRequest(msg({ host: "", headers: { Accept: { values: ["*/*"] } } })).headers).toEqual([["Accept", "*/*"]]);
      const request = { ...msg().request, headers: {} } as HttpRequest;
      delete (request as Partial<HttpRequest>).host;
      expect(fromTransformRequest({ context: msg().context, request }).headers).toEqual([]);
    });

    it("the carrier keeps duplicateHeaders: true (false would drop rows 18b, 39f, 40b, 44f and refuse less)", async () => {
      const { IRON_PROXY_CAPABILITIES } = await import("@/server/egress-adapters/iron-proxy/handler");
      expect(IRON_PROXY_CAPABILITIES.duplicateHeaders).toBe(true);
    });
  });

  it("returns a frozen header list", () => {
    expect(Object.isFrozen(fromTransformRequest(msg()).headers)).toBe(true);
  });
});
