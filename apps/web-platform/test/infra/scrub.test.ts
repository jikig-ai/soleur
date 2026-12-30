// The scrubber of the egress measure harness (#14436): this repository's workflow logs are public.
import { describe, expect, it } from "vitest";

import { scrubSecrets, SECRETS, short } from "./egress-chain/scrub.mjs";

const SECRET = "measuredecoy_synthesized~value-0123456789";
const basic = (user: string, enc: "base64" | "base64url" = "base64") => Buffer.from(`${user}:${SECRET}`).toString(enc);

describe("scrubSecrets", () => {
  it("removes a credential as it is, every time", () => {
    expect(scrubSecrets(`a ${SECRET} b ${SECRET}`, [SECRET])).toBe("a <redacted> b <redacted>");
  });

  // One, two and three bytes before the credential: the three ways base64 can show it.
  it.each(["", "x", "xy", "router", "x-access-token"])("removes it from the Basic value of user %j, in both alphabets", (user) => {
    for (const enc of ["base64", "base64url"] as const) {
      const value = basic(user, enc);
      const out = scrubSecrets(`Proxy-Authorization: Basic ${value}`, [SECRET]);
      expect(out).toContain("<redacted>");
      // What is left is the user name and the colon, and at most the one character on each side that the credential shares.
      const [before, after, ...more] = out.replace("Proxy-Authorization: Basic ", "").split("<redacted>");
      expect(more).toEqual([]);
      const own = user.length + 1;
      expect(before).toBe(value.slice(0, Math.ceil((own * 8) / 6)));
      expect(after.replace(/=+$/, "").length).toBeLessThanOrEqual(1);
    }
  });

  it("a text for a log is scrubbed before it is cut, so no part of a credential is left at the end", () => {
    SECRETS.add(SECRET);
    try {
      expect(short(`error:\n  ${SECRET} was refused`, 20)).toBe("error: <redacted> wa");
      expect(short(`user=${basic("x")}`, 24)).not.toContain(basic("x").slice(4, 12));
    } finally {
      SECRETS.delete(SECRET);
    }
    expect(short(undefined)).toBe("");
  });

  it("an empty credential removes nothing, and other text stays", () => {
    expect(scrubSecrets("Basic eDp5", ["", SECRET])).toBe("Basic eDp5");
  });
});
