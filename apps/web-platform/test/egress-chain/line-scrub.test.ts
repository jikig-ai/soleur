// #11637 PR-3b2 Phase 6, B-3 (CLO B-3, AC-B6; plan "P7 logs"): the injector's audit lines, relayed on the hook's stdout and
// stderr, reach the dispatcher's logger only as the scrubber's closed field set. A synthesized marker in the path, the query
// and the body never survives, at any level; a non-JSON or oversized line is dropped whole.
import { PassThrough } from "node:stream";

import { describe, expect, it } from "vitest";

import { MAX_LINE_CHARS, pipeScrubbedLines, scrubChildLine, type ScrubbedLine } from "@/server/egress-chain/line-scrub";

const HOSTS = ["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"] as const;
const MARK = "B3MARKER";
const audit = (o: Record<string, unknown> = {}) =>
  JSON.stringify({
    level: "INFO",
    msg: `request GET /${MARK}-path?q=${MARK}-query`,
    host: "api.github.com",
    path: `/repos/acme/${MARK}-path`,
    query: `token=${MARK}-query`,
    url: `https://api.github.com/${MARK}-url?x=${MARK}`,
    body: `{"secret":"${MARK}-body"}`,
    headers: { authorization: `Bearer ${MARK}-hdr` },
    method: "get",
    status: 200,
    ...o,
  });

describe("scrubChildLine", () => {
  it("keeps only level, exact inject host, status and method; the marker survives nowhere", () => {
    const out = scrubChildLine(audit(), HOSTS);
    expect(out).toEqual({ level: "info", host: "api.github.com", status: 200, method: "GET" });
    expect(JSON.stringify(out)).not.toContain(MARK);
  });

  it.each([
    ["a host with a path", `api.github.com/${MARK}`],
    ["a host with userinfo", `${MARK}@api.github.com`],
    ["a host with a port", "api.github.com:443"],
    ["another host", `${MARK}.example.test`],
  ])("%s reads `other`, never echoed", (_n, host) => {
    expect(scrubChildLine(audit({ host }), HOSTS)).toMatchObject({ host: "other" });
  });

  it.each([
    ["plain text", `GET /${MARK}-path?${MARK}-query`],
    ["a JSON array", JSON.stringify([MARK])],
    ["a JSON string", JSON.stringify(MARK)],
    ["truncated JSON", audit().slice(0, 40)],
  ])("%s is dropped whole", (_n, line) => {
    expect(scrubChildLine(line, HOSTS)).toBeNull();
  });

  it("an unknown level, method or a non-integer status is absent, not echoed", () => {
    const out = scrubChildLine(audit({ level: MARK, method: MARK, status: `${MARK}` }), HOSTS);
    expect(out).toEqual({ host: "api.github.com" });
  });

  it("an oversized line is dropped", () => {
    expect(scrubChildLine(audit({ pad: "x".repeat(MAX_LINE_CHARS) }), HOSTS)).toBeNull();
  });
});

describe("pipeScrubbedLines", () => {
  const run = (chunks: string[]) => {
    const s = new PassThrough();
    const got: ScrubbedLine[] = [];
    let dropped = 0;
    pipeScrubbedLines(s, HOSTS, (l) => got.push(l), () => void (dropped += 1));
    for (const c of chunks) s.write(c);
    return { got, dropped: () => dropped };
  };

  it("reassembles a line split across chunks, handles CRLF, skips blank lines", () => {
    const line = audit();
    const { got, dropped } = run([line.slice(0, 17), line.slice(17), "\r\n\n", `${audit({ status: 404 })}\n`]);
    expect(got).toEqual([
      { level: "info", host: "api.github.com", status: 200, method: "GET" },
      { level: "info", host: "api.github.com", status: 404, method: "GET" },
    ]);
    expect(dropped()).toBe(0);
  });

  it("an unterminated line past the cap is dropped up to its newline, and the next line still reads", () => {
    const { got, dropped } = run(["y".repeat(MAX_LINE_CHARS + 10), MARK.repeat(100), `\n${audit()}\n`]);
    expect(got).toEqual([{ level: "info", host: "api.github.com", status: 200, method: "GET" }]);
    expect(dropped()).toBe(1);
    expect(JSON.stringify(got)).not.toContain(MARK);
  });

  it("a plain-text line is counted as dropped, never emitted", () => {
    const { got, dropped } = run([`GET /${MARK}\n`]);
    expect(got).toEqual([]);
    expect(dropped()).toBe(1);
  });

  it("an absent stream is a no-op", () => {
    expect(() => pipeScrubbedLines(undefined, HOSTS, () => {})).not.toThrow();
  });
});
