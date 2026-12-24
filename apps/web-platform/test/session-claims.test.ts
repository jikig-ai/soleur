/**
 * #14596: the two closed classes of a session access token (`lib/session-claims.ts`). The browser reads the audience class
 * before it sends a decision; the decide route logs both. No raw claim ever leaves the reader.
 */
import { describe, expect, it } from "vitest";
import { JWT_AUDIENCE } from "@/lib/supabase/tenant";
import { SESSION_AUDIENCE_CLASSES, SIGN_IN_CLASSES, classifyAccessToken } from "@/lib/session-claims";

const b64url = (v: unknown) => Buffer.from(JSON.stringify(v), "utf8").toString("base64url");
const token = (claims: unknown) => `${b64url({ alg: "ES256" })}.${b64url(claims)}.synthetic-signature`;

describe("classifyAccessToken: audience", () => {
  it("knows the audience the server really mints", () => {
    expect(classifyAccessToken(token({ aud: JWT_AUDIENCE })).audience).toBe("runtime");
  });

  it.each([
    ["authenticated", "web"],
    ["soleur-runtime", "runtime"],
    ["Authenticated", "other"],
    ["authenticated ", "other"],
    ["", "other"],
    [["authenticated"], "other"],
    [null, "other"],
    [undefined, "other"],
  ])("aud %j is %s", (aud, expected) => {
    expect(classifyAccessToken(token({ aud })).audience).toBe(expected);
  });
});

describe("classifyAccessToken: sign-in method", () => {
  const m = (method: unknown) => ({ method, timestamp: 1_766_000_000 });
  it.each([
    [[m("oauth")], "oauth"],
    [[m("otp")], "otp"],
    [[m("password")], "password"],
    [["otp"], "otp"],
    [[m("totp")], "other"],
    // Several methods: the class is the one that stands out, whatever the order.
    [[m("otp"), m("oauth")], "otp"],
    [[m("oauth"), m("password")], "password"],
    [[m("password"), m("oauth")], "password"],
    [[m("oauth"), m("saml/example-provider")], "other"],
    [[m("oauth"), {}], "other"],
    [[m("oauth"), null], "other"],
    ["oauth", "other"],
    [{ method: "oauth" }, "other"],
    [[], "missing"],
    [null, "missing"],
    [undefined, "missing"],
  ])("amr %j is %s", (amr, expected) => {
    expect(classifyAccessToken(token({ aud: "authenticated", amr })).signIn).toBe(expected);
  });
});

describe("classifyAccessToken: a token that cannot be read", () => {
  it.each([[null], [undefined], [""], ["abc"], ["a.b"], ["a.b.c.d"], ["a.%%%.c"], [`x.${Buffer.from("nope").toString("base64url")}.y`], [token(null)], [token("text")], [token([1])]])(
    "%j never throws and gives the closed fallback",
    (raw) => {
      expect(classifyAccessToken(raw)).toEqual({ audience: "other", signIn: "missing" });
    },
  );

  it("reads a payload with non-ASCII text and base64url characters", () => {
    const t = token({ aud: "authenticated", name: "Zoë ÿÿÿ ☃ 名前", amr: [{ method: "oauth" }] });
    expect(classifyAccessToken(t)).toEqual({ audience: "web", signIn: "oauth" });
  });

  it("only ever answers from the closed sets, and never echoes a claim", () => {
    const out = classifyAccessToken(token({ aud: "private-value", session_id: "sess-1", amr: [{ method: "private-method", provider: "example-idp" }] }));
    expect(SESSION_AUDIENCE_CLASSES).toContain(out.audience);
    expect(SIGN_IN_CLASSES).toContain(out.signIn);
    expect(JSON.stringify(out)).not.toMatch(/private|sess-1|example-idp/);
  });
});
