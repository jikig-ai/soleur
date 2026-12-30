// The scrubber of the egress measure harness (#14436): this repository's workflow logs are public.
import { describe, expect, it } from "vitest";

import { base64Forms, scrubSecrets } from "./egress-chain/scrub.mjs";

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
      // What is left of the value decodes to nothing of the credential.
      const left = out.replace("Proxy-Authorization: Basic ", "").split("<redacted>");
      for (const part of left) expect(part.length).toBeLessThan(user.length * 2 + 8);
      expect(base64Forms(SECRET).some((f) => out.includes(f))).toBe(false);
    }
  });

  it("an empty credential removes nothing, and other text stays", () => {
    expect(scrubSecrets("Basic eDp5", ["", SECRET])).toBe("Basic eDp5");
  });
});
