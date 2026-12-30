/**
 * AC4 — command/output redaction at the `command_stream` emit boundary.
 *
 * `redactCommandForDisplay` is the command-shaped wrapper over the
 * extended `redactGithubSourcedText` allowlist. It must redact:
 *   1. GitHub installation/OAuth tokens   (`ghs_…`, `gho_…` — already covered
 *      by API_KEY_RE, asserted here to pin the contract).
 *   2. `GH_TOKEN=<value>` / generic `<UPPER_TOKEN|KEY|SECRET|PASSWORD|PAT>=`
 *      env-assignments (new; preserves the key name like AWS_SECRET_ASSIGN_RE).
 *   3. `Authorization: <Bearer|Basic|token> <value>` header literals (new).
 *
 * Benign commands MUST pass through byte-for-byte unchanged.
 *
 * The three PII-scrubber invariants from `redaction-allowlist.ts:9-14`
 * (max-input bound, alphabet-aware, no `/g`+`.test()` gate) are inherited
 * from the underlying module; this suite asserts the command-display contract.
 */
import { describe, test, expect } from "vitest";
import {
  redactCommandForDisplay,
  redactOutputForDisplay,
  redactGithubSourcedText,
} from "../../lib/safety/redaction-allowlist";

// Synthesized non-secrets — structurally valid token SHAPES, never real
// credentials (cq-test-fixtures-synthesized-only).
const GHS = "ghs_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5";
const GHO = "gho_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5";
const PAT_VALUE = "p4t_synthetic_value_0123456789ABCDEF";

describe("redactCommandForDisplay (AC4)", () => {
  test("redacts a `ghs_` GitHub installation token", () => {
    const out = redactCommandForDisplay(`git clone https://x-access-token:${GHS}@github.com/o/r.git`);
    expect(out).not.toContain(GHS);
    expect(out).toContain("[redacted-key]");
  });

  test("redacts a `gho_` OAuth token", () => {
    const out = redactCommandForDisplay(`curl -H "x: ${GHO}" https://api.github.com`);
    expect(out).not.toContain(GHO);
    expect(out).toContain("[redacted-key]");
  });

  test("redacts a `GH_TOKEN=<value>` env-assignment, preserving the key name", () => {
    const out = redactCommandForDisplay(`GH_TOKEN=${PAT_VALUE} gh pr list`);
    expect(out).not.toContain(PAT_VALUE);
    expect(out).toContain("GH_TOKEN=[redacted-key]");
  });

  test("redacts a generic `<NAME>_SECRET=<value>` env-assignment", () => {
    const out = redactCommandForDisplay(`MY_API_SECRET='${PAT_VALUE}' run`);
    expect(out).not.toContain(PAT_VALUE);
    expect(out).toContain("MY_API_SECRET=[redacted-key]");
  });

  test("redacts an `Authorization: Bearer <value>` header literal", () => {
    const out = redactCommandForDisplay(`curl -H "Authorization: Bearer ${PAT_VALUE}" https://api`);
    expect(out).not.toContain(PAT_VALUE);
    expect(out).toContain("Authorization: [redacted-token]");
  });

  test("redacts an `Authorization: token <value>` header literal", () => {
    const out = redactCommandForDisplay(`Authorization: token ${PAT_VALUE}`);
    expect(out).not.toContain(PAT_VALUE);
    expect(out).toContain("Authorization: [redacted-token]");
  });

  test("benign `git status` passes through unchanged", () => {
    expect(redactCommandForDisplay("git status")).toBe("git status");
  });

  test("benign `ls -la` passes through unchanged", () => {
    expect(redactCommandForDisplay("ls -la")).toBe("ls -la");
  });

  test("empty / non-string inputs are safe", () => {
    expect(redactCommandForDisplay("")).toBe("");
    // @ts-expect-error — defensive runtime guard for non-string callers.
    expect(redactCommandForDisplay(undefined)).toBe("");
  });
});

describe("redactGithubSourcedText extensions (env-assignment + Authorization)", () => {
  test("GH_TOKEN= assignment redacted at the module level", () => {
    const out = redactGithubSourcedText(`export GH_TOKEN=${PAT_VALUE}`);
    expect(out).not.toContain(PAT_VALUE);
    expect(out).toContain("GH_TOKEN=[redacted-key]");
  });

  test("Authorization header redacted at the module level", () => {
    const out = redactGithubSourcedText(`Authorization: Basic ${PAT_VALUE}`);
    expect(out).not.toContain(PAT_VALUE);
    expect(out).toContain("Authorization: [redacted-token]");
  });

  test("a lowercase `password=` assignment is NOT over-matched (env shape is UPPER-anchored)", () => {
    // The env-assignment regex anchors on UPPER_SNAKE keys to avoid eating
    // arbitrary `foo=bar` flags. A bare lowercase `password=x` is left to
    // other gates; assert the benign flag shape survives.
    const out = redactCommandForDisplay("./run --verbose=true");
    expect(out).toBe("./run --verbose=true");
  });
});

describe("connection-string userinfo redaction (Finding 3 — non-sentinel secrets)", () => {
  // ENV_CRED_ASSIGN only matches credential-noun-suffixed UPPER_SNAKE keys;
  // `URL`/`URI` are NOT in that set, so `DATABASE_URL=postgres://u:p@h`
  // previously survived. The connection-string userinfo pattern redacts the
  // PASSWORD in any `scheme://user:password@host` regardless of key name.
  test("DATABASE_URL= postgres connection string redacts the password", () => {
    const out = redactCommandForDisplay(
      "DATABASE_URL=postgres://u:p4ssw0rd@db:5432/x",
    );
    expect(out).not.toContain("p4ssw0rd");
    expect(out).toContain("[redacted-password]");
    // user + host survive (only the password run is replaced)
    expect(out).toContain("postgres://u:");
    expect(out).toContain("@db:5432/x");
  });

  test("bare `mongodb://admin:s3cret@h` redacts the password", () => {
    const out = redactCommandForDisplay("mongodb://admin:s3cret@h");
    expect(out).not.toContain("s3cret");
    expect(out).toContain("mongodb://admin:[redacted-password]@h");
  });

  test("MONGODB_URI= with userinfo redacts the password", () => {
    const out = redactCommandForDisplay(
      "MONGODB_URI=mongodb://admin:s3cretValue@cluster0/db",
    );
    expect(out).not.toContain("s3cretValue");
    expect(out).toContain("[redacted-password]");
  });

  test("bare `redis://u:secret@h` redacts the password", () => {
    const out = redactCommandForDisplay("redis://u:secretpw@h:6379");
    expect(out).not.toContain("secretpw");
    expect(out).toContain("redis://u:[redacted-password]@h:6379");
  });

  test("benign `https://example.com/path` (NO userinfo) is unchanged", () => {
    expect(redactCommandForDisplay("https://example.com/path")).toBe(
      "https://example.com/path",
    );
  });

  test("benign `scheme://user@host` (user only, no password) is not touched by the userinfo gate", () => {
    // Only `user:password@` userinfo is a connection-string leak; a bare
    // `user@host` (no colon-delimited password) MUST NOT be redacted by the
    // connection-string pattern. (A `user@host.tld` would still trip the
    // pre-existing EMAIL_RE — that's a separate gate — so use a TLD-less host.)
    expect(redactCommandForDisplay("git remote add o ssh://git@localhost/r")).toBe(
      "git remote add o ssh://git@localhost/r",
    );
  });

  // #10054: the approval card now carries every non-safe Bash command, so the flag shapes a lowercase key or a
  // space-separated value hide from the env-assignment rule are redacted (value only; the name stays readable).
  test.each([
    ["terraform destroy -var 'db_password=hunter2xyz'", "hunter2xyz", "-var 'db_password=[redacted-key]"],
    ["terraform apply -var api_key=abc123def", "abc123def", "-var api_key=[redacted-key]"],
    ["mytool --token s3cr3tvalue run", "s3cr3tvalue", "--token [redacted-key]"],
    ["mytool --password=s3cr3tvalue run", "s3cr3tvalue", "--password=[redacted-key]"],
    ["PGPASSWORD=s3cr3tvalue psql -h db", "s3cr3tvalue", "PGPASSWORD=[redacted-key]"],
  ])("credential flag shape %s drops the value and keeps the name", (cmd, secret, kept) => {
    const out = redactCommandForDisplay(cmd);
    expect(out).not.toContain(secret);
    expect(out).toContain(kept);
  });

  test("a benign `-var region=eu-west-1` and `--tokens-per-minute 60` are unchanged (retention control)", () => {
    expect(redactCommandForDisplay("terraform plan -var region=eu-west-1")).toBe("terraform plan -var region=eu-west-1");
    expect(redactCommandForDisplay("bench --tokens-per-minute 60")).toBe("bench --tokens-per-minute 60");
  });
});

// #14892: `gh ... --allow-escape-sequences` prints a log with its colour codes. The letter that ends a code is a word character, so
// a token right behind it had no word boundary and was shown.
describe("redactOutputForDisplay", () => {
  const ESC = "\u001b";
  test.each([
    ["behind a colour code", `${ESC}[31m${GHS}${ESC}[0m`, "[redacted-key]"],
    ["behind a character-set code", `${ESC}(B${GHS}`, "[redacted-key]"],
    ["behind a cursor code", `${ESC}[?25h${GHS}`, "[redacted-key]"],
    ["behind a two-byte code", `${ESC}7${GHS}`, "[redacted-key]"],
    ["behind an 8-bit code", `\u009b31m${GHS}`, "[redacted-key]"],
    ["behind a code that reads like an address", `${ESC}[38:2::255:100:0m${GHS}`, "[redacted-key]"],
    ["with a coloured name and a coloured value", `${ESC}[1mGH_TOKEN=${ESC}[0m${GHS} end`, "GH_TOKEN=[redacted-key] end"],
    ["with its name and a code between them", `GH_TOKEN=${ESC}[32m${GHS}${ESC}[0m`, "GH_TOKEN=[redacted-key]"],
  ])("a token %s is redacted", (_name, output, shown) => {
    expect(redactOutputForDisplay(output)).toBe(shown);
  });

  const JWT_PARTS = ["eyJhbGciOiJIUzI1NiJ9", "eyJzdWIiOiJ4In0", "c2lnbmF0dXJl-X2lzX3N5bnRoZXRpYw"];
  const jwt = JWT_PARTS.join(".");
  const slack = `${"xoxb"}-555123-4567-555-123-4567-abcDEFghiJKLmnoPQR`;
  test.each([
    ["a token with a code inside", `${GHS.slice(0, 12)}${ESC}[0m${GHS.slice(12)}`],
    ["a token behind a word and a code", `name${ESC}[20G${GHS}`],
    ["a token split after a part that is one by itself", `${GHS}${ESC}[0m${GHS.slice(4)}`],
    ["a token of numbers split by a code", `${ESC}[31m${slack.slice(0, 4)}${ESC}[m${slack.slice(4)}`],
    ["a JWT split behind the - of its signature", `${jwt.slice(0, jwt.indexOf("-") + 1)}${ESC}[0m${jwt.slice(jwt.indexOf("-") + 1)}`],
    ["a header with a code before its value", `Authorization: ${ESC}[31mBearer ${GHS}`],
    ["an address with a word right behind its code", `198.51.100.42${ESC}[0mactive`],
    ["a token behind a bare ESC", `${ESC}${GHS}`],
    ["a token behind a cut code", `${ESC}[${GHS}`],
    ["a token behind a code that ordinary tools do not print", `${ESC}%G${GHS}`],
    ["a name behind a bare ESC", `${ESC}PGPASSWORD=hunter2hunter2`],
    ["a name behind a cut code that ends like a cursor code", `${ESC}[Authorization: Bearer hunter2hunter2`],
    ["a name behind a cut colour code", `${ESC}[0;aws_secret_access_key=${"aB3".repeat(13)}x`],
    ["a flag behind a bare ESC", `${ESC}--token hunter2hunter2`],
    ["a name behind a cut code, with a coloured token before it", `${ESC}[31m${GHS} ${ESC}[Authorization: Bearer hunter2hunter2`],
    ["a token split by a code that ends in a digit", `${slack.slice(0, 4)}${ESC}8${slack.slice(4)}`],
    ["a name behind a cut code, with an address inside the value", `${ESC}[Authorization: Bearer Zq7Xw2Kp9Lm4-192.0.2.7-Zq7Xw2Kp9Lm4`],
    ["a name behind a cut code, with a code in the value", `${ESC}[Authorization: Bearer ${GHS}${ESC}[0m,hunter2hunter2`],
    ["a split token whose first letter could end a rare code", `${ESC}[${GHS.slice(0, 12)}${ESC}[0m${GHS.slice(12)}`],
    ["an id whose first digits a cut code took", `${ESC}[1234A678-1234-4abc-8def-1234567890ab`],
    ["an id whose first digits end in B", `${ESC}[1234B678-1234-4abc-8def-1234567890ab`],
    ["an id whose first digits end in C", `${ESC}[1234C678-1234-4abc-8def-1234567890ab`],
    ["an id behind more digits of the cut code", `${ESC}[310A12BC34-1234-4234-8234-1234567890AB`],
    ["an id whose first digit is a code", `${ESC}723e4567-e89b-42d3-a456-426614174000`],
    ["a name behind a cut code, before a second secret of the same kind", `${ESC}[Authorization: Bearer hunter2hunter2' -H 'Authorization: Bearer other2other2`],
    ["an address whose first digits a cut code took", `${ESC}[2001:0DB8:85a3:0000:0000:8a2e:0370:7334`],
    ["an id behind a cut code that ends like no known one", `${ESC}[123e4567-e89b-42d3-a456-426614174000`],
    ["a name behind a cut code with a digit", `${ESC}[1Authorization: Bearer hunter2hunter2`],
    ["a name that a cut code starts and another code splits", `${ESC}[Auth${ESC}[31morization: Bearer hunter2hunter2`],
    ["an unknown code inside a value", `API_KEY=${ESC}%Ghunter2hunter2`],
    ["a title code before a split token", `${ESC}]0;${GHS.slice(0, 12)}${ESC}[0m${GHS.slice(12)}`],
    ["a link code", `see ${ESC}]8;;https://a.example${ESC}\\\\here${ESC}]8;;${ESC}\\\\`],
  ])("%s: not safe to judge, so that line and the next are hidden", (_name, line) => {
    expect(redactOutputForDisplay(`before\n${line}\nnext\nafter`)).toBe("before\n[line hidden]\n[line hidden]\nafter");
  });

  test.each([
    ["a coloured name and a coloured value", `${ESC}[1mGH_TOKEN=${ESC}[0m\n${ESC}[32mhunter2hunter2${ESC}[0m`],
    ["a name that a code splits", `${ESC}[1mAuthoriz${ESC}[0mation: Bearer\nhunter2hunter2`],
    ["a name behind a rare code", `${ESC}%G API_KEY=\nhunter2hunter2`],
    ["a name that a rare code splits", `Authorization: ${ESC}[5nBearer\nhunter2hunter2`],
    ["a name that a cut code starts", `${ESC}[Authorization:\n Bearer hunter2hunter2`],
    ["a flag behind a title code", `${ESC}]0;t\u0007 gh --token\nhunter2hunter2`],
    ["empty lines between them", `${ESC}%G API_KEY=\n\n${ESC}[0m\nhunter2hunter2`],
    ["lines of blanks between them", `${ESC}%G API_KEY=\r\n\r\n  \nhunter2hunter2`],
  ])("the value on the line after a hidden name: %s", (_name, output) => {
    const shown = redactOutputForDisplay(`${output}\nafter`);
    expect(shown).not.toContain("hunter2");
    expect(shown).toMatch(/\[line hidden\]\nafter$/);
  });

  test("a hidden line that holds the name of the value below it hides that one too", () => {
    expect(redactOutputForDisplay(`${ESC}%G x\ny API_KEY=\nhunter2hunter2\nafter`)).toBe("[line hidden]\n[line hidden]\n[line hidden]\nafter");
  });

  test("hiding stops after the next line, before a secret of its own further down", () => {
    expect(redactOutputForDisplay(`${ESC}%G x\none\ntwo\nGH_TOKEN=${GHS}`)).toBe("[line hidden]\n[line hidden]\ntwo\nGH_TOKEN=[redacted-key]");
  });

  test("a code of thousands of digits is judged in reasonable time", () => {
    const start = process.cpuUsage().user;
    expect(redactOutputForDisplay(`${ESC}[${"99999:".repeat(1360)}A x`)).toBe(" x");
    expect((process.cpuUsage().user - start) / 1000).toBeLessThan(1000);
  });

  test("a value on the next line is redacted, and a line after it is still judged by its own codes", () => {
    expect(redactOutputForDisplay(`${ESC}[1mX_TOKEN= Authorization: Bearer${ESC}[0m \nhunter2hunter2`)).not.toContain("hunter2");
    expect(redactOutputForDisplay(`Authorization:\n Bearer abc\n${ESC}[0mx ${ESC}%G${GHS}`)).toBe("Authorization: [redacted-token]\n[line hidden]");
  });

  test("a coloured empty name at a line end hides that line and the next, not the whole output", () => {
    const name = `${ESC}[32m+${ESC}[m${ESC}[32mAPI_KEY=${ESC}[m`;
    expect(redactOutputForDisplay(`${ESC}[1ma${ESC}[m\n${name}\nb\nc`)).toBe("a\n[line hidden]\n[line hidden]\nc");
  });

  test("a password with an address behind it does not survive", () => {
    expect(redactOutputForDisplay(`${ESC}[31mpostgres://app:Secret#9xy@db.example.com/x`)).toBe(
      "postgres://app:[redacted-password]@db.example.com/x",
    );
  });

  test("coloured output without a secret keeps its words", () => {
    expect(redactOutputForDisplay(`${ESC}[1mdiff --git a/x b/x${ESC}[m\n${ESC}[32m+${ESC}[m${ESC}[32mconst a = 1;${ESC}[m`)).toBe(
      "diff --git a/x b/x\n+const a = 1;",
    );
    expect(redactOutputForDisplay(`${ESC}[2K${ESC}[1A${ESC}[2Kdone${ESC}[?25h\n${ESC}[38:2::255:100:0mok${ESC}(B${ESC}[m`)).toBe("done\nok");
    expect(redactOutputForDisplay(`${ESC}[H${ESC}[3J${ESC}[1B${ESC}[2C${ESC}[1Dready${ESC}[?25l`)).toBe("ready");
  });

  test("a long densely coloured output keeps every line, wherever the text behind a line is cut", () => {
    for (let width = 1; width <= 12; width++) {
      const lines = Array.from({ length: 40 }, () => `${ESC}[1;34m"${"k".repeat(width)}"${ESC}[0m${ESC}[1;39m:${ESC}[0m ${ESC}[0;32m"v"${ESC}[0m`);
      expect(redactOutputForDisplay(lines.join("\n"))).toBe(Array(40).fill(`"${"k".repeat(width)}": "v"`).join("\n"));
    }
  });

  test("text without codes is unchanged, bracketed words included", () => {
    const output = "[ERROR] a\n[1mb] c\r\n\td (B) é";
    expect(redactOutputForDisplay(output)).toBe(output);
  });

  test("a command keeps its codes: an approver sees what runs", () => {
    expect(redactCommandForDisplay(`printf '${ESC}[31mx'`)).toBe(`printf '${ESC}[31mx'`);
  });
});
