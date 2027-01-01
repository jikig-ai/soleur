// The scrubber of the egress measure harness (#14436): this repository's workflow logs are public.
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { stripComments } from "../approval/source-scan";
import { carries, scrubSecrets, scrubStream, SECRETS, short } from "./egress-chain/scrub.mjs";

const SECRET = "measuredecoy_synthesized~value-0123456789";
const basic = (user: string, enc: "base64" | "base64url" = "base64") => Buffer.from(`${user}:${SECRET}`).toString(enc);

describe("carries", () => {
  it.each(["", "x", "xy", "router", "x-access-token"])("finds the credential behind user %j, in both alphabets", (user) => {
    for (const enc of ["base64", "base64url"] as const) expect(carries(`Basic ${basic(user, enc)}`, SECRET)).toBe(true);
  });

  it("finds it in clear, and not in a header that has another value", () => {
    expect(carries(`token ${SECRET}`, SECRET)).toBe(true);
    expect(carries(`Basic ${Buffer.from("x-access-token:another-value-0123456789").toString("base64")}`, SECRET)).toBe(false);
    expect(carries(null, SECRET)).toBe(false);
  });
});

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

  it("a scrubbed stream passes on no credential, also one that is drawn later", () => {
    const [written, secrets] = [[] as string[], new Set<string>()];
    const stream = { write: (chunk: string) => void written.push(chunk) };
    scrubStream(stream, secrets);
    secrets.add(SECRET);
    stream.write(`{"msg":"${SECRET}"}\n`);
    expect(written).toEqual(['{"msg":"<redacted>"}\n']);
  });

  it("the session suite scrubs the logger once, before it draws a credential or starts anything", () => {
    const code = stripComments(readFileSync(join(__dirname, "egress-chain", "session-rows.ts"), "utf8"), "session-rows.ts");
    const main = code.slice(code.indexOf("async function main("));
    expect(code.match(/\bscrubStream\(/g)).toHaveLength(1);
    const at = main.indexOf("\n  scrubStream(logStream(), S.secrets);\n");
    expect(at).toBeGreaterThan(0);
    expect(main.slice(0, at)).not.toMatch(/\bawait\b|\bsecret\(/);
  });

  it("an error thrown in a callback is scrubbed too, and still ends the process with a failure", () => {
    const code = `import { scrubCrashes, SECRETS } from ${JSON.stringify(join(__dirname, "egress-chain", "scrub.mjs"))};
      SECRETS.add("${SECRET}"); scrubCrashes("probe"); setTimeout(() => { throw new Error("got ${SECRET}"); }, 0);`;
    const child = spawnSync(process.execPath, ["--input-type=module", "-e", code], { encoding: "utf8" });
    expect(child.status).toBe(2);
    expect(child.stderr).toContain("probe: uncaught: Error: got <redacted>");
    expect(child.stderr).not.toContain(SECRET);
  });

  it.each(["premise-probe.mjs", "session-rows.ts", "memory-peak-container.mjs"])("%s has that in place before it starts", (file) => {
    const source = stripComments(readFileSync(join(__dirname, "egress-chain", file), "utf8"), file);
    expect(source).toMatch(new RegExp(`^scrubCrashes\\("${file.replace(/\..*$/, "")}"\\);\\nmain\\(\\)`, "m"));
  });

  it("an empty credential removes nothing, and other text stays", () => {
    expect(scrubSecrets("Basic eDp5", ["", SECRET])).toBe("Basic eDp5");
  });
});
