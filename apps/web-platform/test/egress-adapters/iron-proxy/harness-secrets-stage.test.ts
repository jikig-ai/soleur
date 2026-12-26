// #11637 PR-3e (plan M4, Guard 1): the self-test of the conformance harness's model of the secrets stage. A model that ignored
// `replace` would keep the conformance rows green while proving nothing.
import { describe, expect, it } from "vitest";

import { injectorSecrets } from "../../credential-broker/conformance/harness-iron-proxy";
import { DECOY, STAND_IN, type ForwardedRequest } from "../../credential-broker/conformance/world";

describe("the iron-proxy harness's secrets stage (built from the production config)", () => {
  const stage = injectorSecrets({ repositories: ["acme/widgets"], repositoryIds: [4242], credentialStandIn: STAND_IN });
  const send = (over: Partial<ForwardedRequest>) =>
    stage({ method: "GET", host: "api.github.com", requestTarget: "/repos/acme/widgets/issues", headers: [["Authorization", `token ${STAND_IN}`]], body: new Uint8Array(0), ...over }).headers;
  const basic = (v: string) => `Basic ${Buffer.from(`x-access-token:${v}`).toString("base64")}`;

  it("control: the stand-in in Authorization on an own path becomes the token, in both forms", () => {
    expect(send({})).toEqual([["Authorization", `token ${DECOY}`]]);
    expect(send({ host: "github.com", requestTarget: "/acme/widgets.git/info/refs?service=git-upload-pack", headers: [["Authorization", basic(STAND_IN)]] })).toEqual([["Authorization", basic(DECOY)]]);
    expect(send({ requestTarget: "/repositories/4242/issues?page=2" })).toEqual([["Authorization", `token ${DECOY}`]]);
  });
  it("a request WITHOUT the stand-in gets no token (a stage that ignored `replace` and injected fails here)", () => {
    expect(send({ headers: [["Accept", "*/*"]] })).toEqual([["Accept", "*/*"]]);
    expect(send({ headers: [["Authorization", "token mine"]] })).toEqual([["Authorization", "token mine"]]);
  });
  it.each<[string, Partial<ForwardedRequest>]>([
    ["another repository's path", { requestTarget: "/repos/other/repo/issues" }],
    ["another repository's id", { requestTarget: "/repositories/42421/issues" }],
    ["a write on the own id", { method: "PATCH", requestTarget: "/repositories/4242" }],
    ["the own path in another case", { requestTarget: "/repos/Acme/Widgets/issues" }],
    ["a method no rule names", { method: "OPTIONS" }],
    ["a host no rule names", { host: "uploads.github.com" }],
    ["a host outside the inject set", { host: "example.com" }],
    ["the header key in lowercase", { headers: [["authorization", `token ${STAND_IN}`]] }],
    ["another header", { headers: [["X-Auth", STAND_IN]] }],
  ])("%s: the stand-in stays the stand-in", (_n, over) => {
    expect(JSON.stringify(send(over))).toContain(STAND_IN);
    expect(JSON.stringify(send(over))).not.toContain(DECOY);
  });
});
