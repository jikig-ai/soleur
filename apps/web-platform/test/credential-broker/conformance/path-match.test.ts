// #11637 PR-3e (plan M4, Guards 1 and 2): the self-test of the path model that the conformance rows and the drift test lean
// on. A model that matched the raw path would keep those green while proving nothing.
import { describe, expect, it } from "vitest";

import { decodedPath, matchAnyPath, matchPath } from "./path-match";

const PATTERN = "/repos/acme/widgets/*";

describe("path-match (hostmatch.MatchPath over URL.Path)", () => {
  it("a prefix pattern matches the prefix, everything under it, and nothing beside it", () => {
    for (const p of ["/repos/acme/widgets", "/repos/acme/widgets/", "/repos/acme/widgets/a/b"]) expect(matchPath(PATTERN, p), p).toBe(true);
    for (const p of ["/repos/acme/widgets-2", "/repos/acme/widgets2/a", "/repos/acme", "/repos/Acme/widgets/a", ""]) expect(matchPath(PATTERN, p), p).toBe(false);
  });
  it("any other pattern is exact", () => {
    expect(matchPath("/acme/widgets.git/info/refs", "/acme/widgets.git/info/refs")).toBe(true);
    expect(matchPath("/acme/widgets.git/info/refs", "/acme/widgets.git/info/refs/x")).toBe(false);
  });
  it("the compared path is the DECODED one, without the query (a raw-path model fails here)", () => {
    expect(decodedPath("/repos/acme/widget%73/a%2Fb?x=/c%20")).toBe("/repos/acme/widgets/a/b");
    expect(matchAnyPath([PATTERN], "/repos/acme/widget%73/compare/other:main")).toBe(true);
    expect(matchAnyPath([PATTERN], "/x?y=/repos/acme/widgets/a")).toBe(false);
  });
  it("no path list means every path, as the injector reads it; a glob the renderer never writes is an error", () => {
    expect(matchAnyPath([], "/anything")).toBe(true);
    expect(matchAnyPath(undefined, "/anything")).toBe(true);
    expect(() => matchPath("/a/*/b", "/a/x/b")).toThrow(/glob/);
    expect(() => matchPath("/a*/*", "/a/x")).toThrow(/glob/);
  });
});
