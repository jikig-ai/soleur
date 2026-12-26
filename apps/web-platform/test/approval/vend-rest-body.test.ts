/**
 * The parser of a REST write's body (#13872): what the Owner's card can show whole, and nothing else. Every body here is a
 * literal byte fixture; the sha256 binding and the schema around it are tested in canonical-vend.test.ts.
 */
import { describe, expect, it } from "vitest";

import { decodeVendRestBody, isStorable, parseVendRestBody, VEND_REST_BODY_CAP_BYTES } from "@/server/approval/vend-rest-body";
import { VEND_REF_MAX_BYTES, type VendRestTemplate } from "@/server/approval/canonical";

const PULLS = "/repos/{repo}/pulls" satisfies VendRestTemplate;
const COMMENTS = "/repos/{repo}/issues/{n}/comments" satisfies VendRestTemplate;
const utf8 = (s: string) => new TextEncoder().encode(s);

const REQUIRED = '"title":"T","head":"feat/x","base":"main"';

describe("the cap", () => {
  it("is 64 KiB of raw bytes", () => {
    expect(VEND_REST_BODY_CAP_BYTES).toBe(65_536);
  });
});

describe("decodeVendRestBody", () => {
  it("returns the exact text of UTF-8 bytes, multi-byte characters included", () => {
    const text = '{"body":"é ✓ 😀\\n\\u200b"}';
    expect(decodeVendRestBody(utf8(text))).toBe(text);
  });
  it("refuses a bad byte inside a string", () => {
    expect(decodeVendRestBody(Buffer.concat([utf8('{"body":"a'), Buffer.from([0xff]), utf8('b"}')]))).toBeNull();
  });
  it("refuses a truncated multi-byte sequence at the end", () => {
    expect(decodeVendRestBody(Buffer.from([0x22, 0xe2, 0x9c]))).toBeNull();
  });
  it("keeps a byte order mark, so the parser refuses it", () => {
    const text = decodeVendRestBody(Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), utf8('{"body":"a"}')]));
    expect(text).toBe('\ufeff{"body":"a"}');
    expect(parseVendRestBody(COMMENTS, text as string)).toBeNull();
  });
});

describe("a pull request", () => {
  it("returns every member under its own name", () => {
    expect(
      parseVendRestBody(PULLS, `{${REQUIRED},"body":"D","draft":true,"maintainer_can_modify":false}`),
    ).toEqual({ endpoint: "pull-request", title: "T", head: "feat/x", base: "main", body: "D", draft: true, maintainerCanModify: false });
  });
  it("leaves an unset member out, so unset differs from empty and from false", () => {
    const p = parseVendRestBody(PULLS, `{${REQUIRED}}`);
    expect(p).toEqual({ endpoint: "pull-request", title: "T", head: "feat/x", base: "main" });
    expect(Object.keys(p as object)).toEqual(["endpoint", "title", "head", "base"]);
    expect(parseVendRestBody(PULLS, `{${REQUIRED},"body":""}`)).toMatchObject({ body: "" });
  });
  it("takes a fork head and a 256 code point title", () => {
    expect(parseVendRestBody(PULLS, '{"title":"T","head":"someone:feat/x","base":"main"}')).toMatchObject({ head: "someone:feat/x" });
    expect(parseVendRestBody(PULLS, `{"title":"${"😀".repeat(256)}","head":"a","base":"b"}`)).not.toBeNull();
  });
  it.each([
    ["a missing title", '{"head":"a","base":"b"}'],
    ["a missing head", '{"title":"T","base":"b"}'],
    ["a missing base", '{"title":"T","head":"a"}'],
    ["an unknown member", `{${REQUIRED},"issue":7}`],
    ["a member in another case", `{${REQUIRED},"Draft":true}`],
    ["a __proto__ member", `{${REQUIRED},"__proto__":"x"}`],
    ["an empty title", '{"title":"","head":"a","base":"b"}'],
    ["a title of spaces", '{"title":"  ","head":"a","base":"b"}'],
    ["a title of no-break spaces", '{"title":"\u00a0","head":"a","base":"b"}'],
    ["a title of ideographic spaces", '{"title":"\\u3000","head":"a","base":"b"}'],
    ["a title of 257 code points", `{"title":"${"😀".repeat(257)}","head":"a","base":"b"}`],
    ["a line feed in the title", '{"title":"a\\nb","head":"a","base":"b"}'],
    ["a C1 control in the title", '{"title":"a\\u0085b","head":"a","base":"b"}'],
    ["a null description", `{${REQUIRED},"body":null}`],
    ["a draft that is text", `{${REQUIRED},"draft":"true"}`],
    ["a maintainer setting that is a number", `{${REQUIRED},"maintainer_can_modify":1}`],
    ["an empty head", '{"title":"T","head":"","base":"b"}'],
    ["an empty base", '{"title":"T","head":"a","base":""}'],
    ["a space in the head", '{"title":"T","head":"a b","base":"b"}'],
    ["a non-ASCII base", '{"title":"T","head":"a","base":"m\\u0430in"}'],
    ["a head of 256 characters", `{"title":"T","head":"${"a".repeat(256)}","base":"b"}`],
    ["a line feed at the end of the base", '{"title":"T","head":"a","base":"main\\n"}'],
  ])("%s is refused", (_name, text) => {
    expect(parseVendRestBody(PULLS, text)).toBeNull();
  });

  it("a branch name has the length limit of a push's ref", () => {
    const at = (n: number) => parseVendRestBody(PULLS, `{"title":"T","head":"${"a".repeat(n)}","base":"b"}`);
    expect(at(VEND_REF_MAX_BYTES)).not.toBeNull();
    expect(at(VEND_REF_MAX_BYTES + 1)).toBeNull();
  });
});

describe("a comment", () => {
  it("returns the text, an empty one included", () => {
    expect(parseVendRestBody(COMMENTS, '{"body":"a\\nb"}')).toEqual({ endpoint: "issue-comment", body: "a\nb" });
    expect(parseVendRestBody(COMMENTS, '{"body":""}')).toEqual({ endpoint: "issue-comment", body: "" });
  });
  it.each([
    ["no body member", "{}"],
    ["a pull request member", '{"body":"a","title":"T"}'],
    ["a number", '{"body":1}'],
    ["a nested object", '{"body":{"body":"a"}}'],
    ["a U+0000 escape", '{"body":"a\\u0000b"}'],
    ["a lone surrogate escape", '{"body":"a\\ud800b"}'],
  ])("%s is refused", (_name, text) => {
    expect(parseVendRestBody(COMMENTS, text)).toBeNull();
  });
});

describe("a body that is not one plain JSON object", () => {
  it.each([
    ["an empty body", ""],
    ["white space", " \n"],
    ["not JSON", "body=hello"],
    ["cut JSON", '{"body":"a'],
    ["trailing text", '{"body":"a"} x'],
    ["an array", '["body"]'],
    ["null", "null"],
    ["a string", '"body"'],
    ["a number", "7"],
  ])("%s is refused", (_name, text) => {
    expect(parseVendRestBody(COMMENTS, text)).toBeNull();
  });
  it("JSON white space is accepted", () => {
    expect(parseVendRestBody(COMMENTS, ' {\n\t"body" : "a"\r\n} ')).toEqual({ endpoint: "issue-comment", body: "a" });
  });
});

describe("a member sent twice", () => {
  it.each([
    ["the same spelling", '{"body":"shown","body":"sent"}'],
    ["an escaped spelling", '{"body":"shown","\\u0062ody":"sent"}'],
    ["white space before the colon", '{"body":"shown","body"\n :"sent"}'],
    ["the same value", '{"body":"a","body":"a"}'],
  ])("%s is refused", (_name, text) => {
    expect(parseVendRestBody(COMMENTS, text)).toBeNull();
  });
  it("a description that quotes JSON is accepted, whatever it quotes", () => {
    const text = '{"body":"send {\\"title\\": \\"x\\", \\"title\\" : \\"y\\"} and \\\\\\": end"}';
    expect(parseVendRestBody(COMMENTS, text)).toEqual({ endpoint: "issue-comment", body: 'send {"title": "x", "title" : "y"} and \\": end' });
  });
});

describe("an endpoint without a member table", () => {
  it.each(["/repos/{repo}/issues", "", "__proto__", "constructor", "toString"])("%j is null and never a throw", (template) => {
    expect(parseVendRestBody(template as VendRestTemplate, '{"body":"a"}')).toBeNull();
  });
});

describe("isStorable", () => {
  it("refuses U+0000 and unpaired surrogates in values and keys, at any depth", () => {
    expect(isStorable({ a: ["ok", { b: "😀" }], n: 1, z: null })).toBe(true);
    expect(isStorable("a\u0000")).toBe(false);
    expect(isStorable({ a: ["\ud800"] })).toBe(false);
    expect(isStorable({ "\udc00": 1 })).toBe(false);
  });
});

describe("cost at the cap", () => {
  // The dispatcher runs this for every user. With a required colon in the scan these take seconds (quadratic).
  const fill = (unit: string) => {
    const room = VEND_REST_BODY_CAP_BYTES - '{"body":""}'.length;
    const n = Math.floor(room / unit.length);
    return `{"body":"${unit.repeat(n)}${"a".repeat(room - n * unit.length)}"}`;
  };
  it.each([
    ["escaped quotes", fill('\\"')],
    ["escaped quotes and colons", fill('\\":')],
    ["escaped backslashes", fill("\\\\")],
    ["spaces", fill(" ")],
    ["an unterminated run of quotes", '"'.repeat(VEND_REST_BODY_CAP_BYTES)],
  ])("%s: the best of 3 runs is under 2,000 ms", (_name, text) => {
    expect(utf8(text).length).toBe(VEND_REST_BODY_CAP_BYTES);
    const runs = [0, 1, 2].map(() => {
      const t = performance.now();
      parseVendRestBody(COMMENTS, text);
      return performance.now() - t;
    });
    expect(Math.min(...runs)).toBeLessThan(2_000);
  }, 60_000);
});
