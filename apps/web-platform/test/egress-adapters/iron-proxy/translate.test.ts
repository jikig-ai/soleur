// #11637 PR-3b1 (F67, F71, F98): iron-proxy's decoded TransformRequestRequest -> the core's InterceptedRequest. Raw: the
// request-target is the wire `url` byte for byte (never a URL parser), duplicates and order of header values are kept, and
// `body()` is memoized with `complete` false only past the cap (iron-proxy cuts at cap + 1).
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
    expect(fromTransformRequest(msg({ headers: undefined })).headers).toEqual([]);
  });

  it("body() resolves the bytes with complete = true up to and including the cap", async () => {
    const atCap = new Uint8Array(VEND_BODY_CAP_BYTES);
    const r = await fromTransformRequest(msg({ body: atCap })).body();
    expect(r.complete).toBe(true);
    expect(r.bytes.length).toBe(VEND_BODY_CAP_BYTES);
    expect(await fromTransformRequest(msg({ body: new Uint8Array([1, 2, 3]) })).body()).toEqual({ bytes: new Uint8Array([1, 2, 3]), complete: true });
  });

  it("body() reports complete = false at cap + 1 (iron-proxy's cut, F71)", async () => {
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

  it("returns a frozen header list", () => {
    expect(Object.isFrozen(fromTransformRequest(msg()).headers)).toBe(true);
  });
});
