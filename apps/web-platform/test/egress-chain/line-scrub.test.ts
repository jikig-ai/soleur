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

  // #11637 PR-3e (CTO N10; CLO K8): the injector nests a request's fields in an `audit` object. This is the shape its audit
  // writer emits (key set and order), with a marker in every field that must not survive.
  const nested = (audit: unknown, top: Record<string, unknown> = {}) =>
    JSON.stringify({ time: "2026-12-26T10:00:00.000000000Z", level: "INFO", msg: "request", audit, ...top });
  const real = (o: Record<string, unknown> = {}) => ({
    host: "api.github.com",
    method: "GET",
    path: `/repos/acme/${MARK}-path`,
    remote_addr: `127.0.0.1:${MARK}`,
    sni: `${MARK}-sni`,
    mode: `${MARK}-mode`,
    action: `${MARK}-action`,
    status_code: 200,
    duration_ms: 12.5,
    ...o,
  });
  const traces = {
    tunnel: { target: `${MARK}-target:443` },
    rejected_by: `${MARK}-rejected`,
    error: `${MARK}-error`,
    request_transforms: [{ name: "grpc", action: "reject", duration_ms: 1, annotations: { soleur_reason: `${MARK}-annotation` } }],
    body_capture: { request_body: `${MARK}-body` },
  };

  it.each([
    ["allowed", nested(real()), { level: "info", host: "api.github.com", status: 200, method: "GET" }],
    ["answered 401", nested(real({ host: "github.com", status_code: 401 })), { level: "info", host: "github.com", status: 401, method: "GET" }],
    ["refused, with every other group", nested(real({ method: "POST", status_code: 403 }), { level: "WARN", ...traces }), { level: "warn", host: "api.github.com", status: 403, method: "POST" }],
    ["errored (no status)", nested(real({ status_code: 0 }), { level: "ERROR", ...traces }), { level: "error", host: "api.github.com", method: "GET" }],
    ["to a host that is not an inject host", nested(real({ host: `${MARK}.example.test` })), { level: "info", host: "other", status: 200, method: "GET" }],
    ["to a host with a port", nested(real({ host: "api.github.com:443" })), { level: "info", host: "other", status: 200, method: "GET" }],
  ])("a real nested line, %s: exactly host, status and method from `audit`, nothing else", (_n, line, want) => {
    const out = scrubChildLine(line, HOSTS);
    expect(out).toEqual(want);
    expect(JSON.stringify(out)).not.toContain(MARK);
  });

  it.each([
    ["an array", [real()]],
    ["a string", JSON.stringify(real())],
    ["null", null],
    ["a number", 7],
  ])("an `audit` that is %s is ignored", (_n, value) => {
    expect(scrubChildLine(nested(value), HOSTS)).toEqual({ level: "info" });
  });

  it("only the injector's own three names are read from `audit`: no alias, no level", () => {
    const out = scrubChildLine(nested({ level: "fatal", sni: "github.com", server_name: "github.com", request_host: "github.com", status: 200, response_status: 200, request_method: "GET" }), HOSTS);
    expect(out).toEqual({ level: "info" });
  });

  it("a top-level key wins over `audit`, also when its value is unusable; each field is decided on its own", () => {
    expect(scrubChildLine(nested(real(), { host: "github.com", status: 404, method: "HEAD" }), HOSTS)).toEqual({ level: "info", host: "github.com", status: 404, method: "HEAD" });
    expect(scrubChildLine(nested(real(), { host: 7, status: MARK, method: MARK }), HOSTS)).toEqual({ level: "info" });
    expect(scrubChildLine(nested(real(), { host: "github.com" }), HOSTS)).toEqual({ level: "info", host: "github.com", status: 200, method: "GET" });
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
