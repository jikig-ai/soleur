// #11637 PR-3b1 (F73, F90, AC-B17, L-j): the egress policy, the one host normalizer and the request-target split.
// Synthesized repositories only.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import { isVendRestEndpoint, VEND_REST_ENDPOINTS } from "@/server/approval/canonical";
import {
  API_HOST,
  CODELOAD_HOST,
  GITHUB_HOST,
  matchPolicy,
  normalizeHost,
  parseRequestTarget,
  READ_RULES,
  resolveRepository,
  REST_WRITE_RULES,
  UPLOADS_HOST,
} from "@/server/credential-broker/egress-policy";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { stringLiteralSites } from "../approval/source-scan";

const SERVER = join(__dirname, "..", "..", "server", "credential-broker");
const target = (raw: string) => {
  const t = parseRequestTarget(raw);
  if (!t) throw new Error(`unparseable fixture ${raw}`);
  return t;
};

describe("host names", () => {
  it("are the inject-host tuple's entries, by name", () => {
    expect([GITHUB_HOST, API_HOST, UPLOADS_HOST, CODELOAD_HOST]).toEqual([...GITHUB_INJECT_HOSTS]);
    expect(GITHUB_HOST).toBe("github.com");
    expect(API_HOST).toBe("api.github.com");
    expect(UPLOADS_HOST).toBe("uploads.github.com");
    expect(CODELOAD_HOST).toBe("codeload.github.com");
  });

  it.each(["egress-policy.ts", "classify.ts", "intercept-contract.ts"])("%s holds no whole-literal inject host (AC-B12a)", (f) => {
    const src = readFileSync(join(SERVER, f), "utf8");
    for (const h of GITHUB_INJECT_HOSTS) expect(stringLiteralSites(src, f, h)).toEqual([]);
  });
});

describe("normalizeHost (F90, row 38)", () => {
  it.each([
    ["api.github.com", "api.github.com"],
    ["API.GITHUB.COM", "api.github.com"],
    ["Api.GitHub.com", "api.github.com"],
    ["api.github.com.", "api.github.com"],
    ["api.github.com:443", "api.github.com"],
    ["GITHUB.COM:443", "github.com"],
    ["codeload.github.com", "codeload.github.com"],
    ["uploads.github.com.", "uploads.github.com"],
  ])("%s is the inject host %s", (raw, host) => {
    expect(normalizeHost(raw)).toEqual({ kind: "inject", host });
  });

  it.each([
    "api.github.com:8443",
    "api.github.com:0443",
    "api.github.com:80",
    "api.github.com:",
    "api.github.com.:443",
    "api.github.com..",
    "api..github.com",
    ".api.github.com",
    "user@api.github.com",
    "user:pw@api.github.com:443",
    "ａｐｉ.github.com", // fullwidth "api"
    "api．github．com", // fullwidth full stops
    "api。github。com", // ideographic full stops
    "api.git­hub.com", // soft hyphen
    "api.git​hub.com", // zero-width space
    " api.github.com",
    "api.github.com\t",
    "api%2egithub.com",
    "[api.github.com]",
    "api.github.com:443:443",
  ])("%j is an inject host in a non-canonical spelling", (raw) => {
    expect(normalizeHost(raw)).toEqual({ kind: "host-spelling" });
  });

  it.each(["example.com", "example.com:8443", "api.github.com.example.com", "github.co", "notgithub.com", "", "evil.com:443", "x"])(
    "%j is not an inject host in any spelling",
    (raw) => {
      expect(normalizeHost(raw)).toEqual({ kind: "other" });
    },
  );

  it("a missing name is other", () => {
    expect(normalizeHost(null)).toEqual({ kind: "other" });
    expect(normalizeHost(undefined)).toEqual({ kind: "other" });
  });
});

describe("parseRequestTarget (row 42)", () => {
  it("splits path, segments and query on the exact bytes", () => {
    expect(parseRequestTarget("/repos/acme/widgets/pulls")).toEqual({
      path: "/repos/acme/widgets/pulls",
      segments: ["repos", "acme", "widgets", "pulls"],
      query: null,
    });
    expect(parseRequestTarget("/repos/acme/widgets?per_page=100&page=2")).toEqual({
      path: "/repos/acme/widgets",
      segments: ["repos", "acme", "widgets"],
      query: "per_page=100&page=2",
    });
    expect(parseRequestTarget("/acme/widgets.git/info/refs?")).toMatchObject({ query: "" });
    expect(parseRequestTarget("/acme/widgets/info/refs/")).toMatchObject({ segments: ["acme", "widgets", "info", "refs", ""] });
    expect(parseRequestTarget("/repos/acme/widgets/contents/a%20b?ref=feat%2Fx")).toMatchObject({ query: "ref=feat%2Fx" });
  });

  it.each([
    "/repos/acme/widgets/../../victim/r",
    "/repos/acme/./widgets",
    "/repos/acme/widgets/..",
    "/repos/acme/%2e%2e/victim",
    "/repos/acme/%2E%2E/victim",
    "/repos/acme%2fvictim/r",
    "/repos/acme%2Fvictim/r",
    "/repos/acme%5cvictim/r",
    "/repos/acme%252e%252e/r",
    "/repos/acme%00/r",
    "/repos/acme\\victim/r",
    "/repos//acme/widgets",
    "/repos/acme/widgets;x=1",
    "/repos/acme/widgets?a=1;b=2",
    "/repos/acme/widgets#frag",
    "/repos/acme/widégets",
    "/repos/acme/widgets?q=é",
    "/repos/acme/wid gets",
    "/repos/acme/widgets%zz",
    "https://api.github.com/repos/acme/widgets",
    "*",
    "repos/acme/widgets",
    "",
  ])("%j is not canonical origin-form", (raw) => {
    expect(parseRequestTarget(raw)).toBeNull();
  });
});

describe("resolveRepository (L-j)", () => {
  it.each([
    [API_HOST, "/repos/acme/widgets", "acme/widgets"],
    [API_HOST, "/repos/Acme/Widgets/pulls", "acme/widgets"],
    [UPLOADS_HOST, "/repos/acme/widgets/releases/1/assets", "acme/widgets"],
    [GITHUB_HOST, "/acme/widgets.git/info/refs", "acme/widgets"],
    [GITHUB_HOST, "/acme/widgets/git-upload-pack", "acme/widgets"],
    [GITHUB_HOST, "/acme/widgets.wiki.git/info/refs", "acme/widgets.wiki"],
    [GITHUB_HOST, "/acme/widgets.wiki/info/refs", "acme/widgets.wiki"],
    [CODELOAD_HOST, "/acme/widgets/tar.gz/refs/heads/main", "acme/widgets"],
  ] as const)("%s %s is %s", (host, raw, repo) => {
    expect(resolveRepository(host, target(raw).segments)).toBe(repo);
  });

  it.each([
    [API_HOST, "/user"],
    [API_HOST, "/repos/acme"],
    [API_HOST, "/orgs/acme/repos"],
    [API_HOST, "/Repos/acme/widgets"],
    [API_HOST, "/repos/-acme/widgets"],
    [API_HOST, "/repos/acme/a%20b"],
    [GITHUB_HOST, "/acme"],
    [GITHUB_HOST, "/acme/.git/info/refs"],
    [CODELOAD_HOST, "/acme"],
    [UPLOADS_HOST, "/acme/widgets"],
  ] as const)("%s %s cannot be resolved", (host, raw) => {
    expect(resolveRepository(host, target(raw).segments)).toBeNull();
  });
});

describe("REST write rules (AC-B17)", () => {
  it("equal VEND_REST_ENDPOINTS exactly, on the API host", () => {
    expect(REST_WRITE_RULES.map((r) => ({ method: r.method, path: r.path }))).toEqual(VEND_REST_ENDPOINTS.map((e) => ({ method: e.method, path: e.path })));
    for (const r of REST_WRITE_RULES) expect(r.host).toBe(API_HOST);
    expect(Object.isFrozen(REST_WRITE_RULES)).toBe(true);
  });

  it("are generated, not copied: egress-policy.ts names no endpoint path", () => {
    const src = readFileSync(join(SERVER, "egress-policy.ts"), "utf8");
    for (const e of VEND_REST_ENDPOINTS) {
      expect(stringLiteralSites(src, "egress-policy.ts", e.path)).toEqual([]);
      expect(src.includes(e.path)).toBe(false);
    }
  });

  it("match exactly what isVendRestEndpoint matches", () => {
    const cases: Array<[string, string]> = [
      ["POST", "/repos/acme/widgets/pulls"],
      ["POST", "/repos/acme/widgets/issues/7/comments"],
      ["POST", "/repos/acme/widgets/issues/0/comments"],
      ["PATCH", "/repos/acme/widgets/pulls"],
      ["DELETE", "/repos/acme/widgets/issues/7/comments"],
      ["POST", "/repos/acme/widgets/pulls/"],
      ["POST", "/repos/acme/widgets/merges"],
    ];
    for (const [method, raw] of cases) {
      const m = matchPolicy(API_HOST, method, target(raw));
      expect(m.route === "rest-write").toBe(isVendRestEndpoint(method, raw, "acme/widgets"));
    }
  });
});

describe("read rules", () => {
  it("are positive per-host templates", () => {
    expect(READ_RULES.map((r) => [r.route, r.host, [...r.methods]])).toEqual([
      ["rest-read", API_HOST, ["GET", "HEAD"]],
      ["codeload-read", CODELOAD_HOST, ["GET", "HEAD"]],
      ["upload-pack-advert", GITHUB_HOST, ["GET"]],
      ["upload-pack", GITHUB_HOST, ["POST"]],
    ]);
    expect(READ_RULES.some((r) => r.host === UPLOADS_HOST)).toBe(false);
  });
});

describe("matchPolicy", () => {
  const route = (host: Parameters<typeof matchPolicy>[0], method: string, raw: string) => matchPolicy(host, method, target(raw));

  it.each([
    [API_HOST, "GET", "/repos/acme/widgets", "rest-read"],
    [API_HOST, "HEAD", "/repos/acme/widgets/pulls/1", "rest-read"],
    [API_HOST, "GET", "/repos/acme/widgets/issues?state=open&per_page=100", "rest-read"],
    [CODELOAD_HOST, "GET", "/acme/widgets/tar.gz/refs/heads/main", "codeload-read"],
    [CODELOAD_HOST, "GET", "/acme/widgets", "unmatched"],
    [GITHUB_HOST, "GET", "/acme/widgets.git/info/refs?service=git-upload-pack", "upload-pack-advert"],
    [GITHUB_HOST, "POST", "/acme/widgets.git/git-upload-pack", "upload-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets.git/info/refs?service=git-receive-pack", "receive-pack-advert"],
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs?service=git-receive-pack", "receive-pack-advert"],
    [GITHUB_HOST, "POST", "/acme/widgets.git/git-receive-pack", "receive-pack"],
    [API_HOST, "POST", "/repos/acme/widgets/pulls", "rest-write"],
    [API_HOST, "POST", "/repos/acme/widgets/issues/12/comments", "rest-write"],
  ] as const)("%s %s %s is %s", (host, method, raw, want) => {
    const m = route(host, method, raw);
    expect(m).toEqual({ route: want, repository: "acme/widgets" });
  });

  it.each([
    // Negative discovery shapes (row 45) and other near misses.
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs?service=git-receive-pack&service=git-receive-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs?service=git-receive-pack&x=1"],
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs/?service=git-receive-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets/git-upload-pack?service=git-receive-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs"],
    [GITHUB_HOST, "HEAD", "/acme/widgets/info/refs?service=git-upload-pack"],
    [GITHUB_HOST, "POST", "/acme/widgets/git-receive-pack?x=1"],
    [GITHUB_HOST, "POST", "/acme/widgets/git-upload-pack?x=1"],
    [GITHUB_HOST, "Post", "/acme/widgets/git-receive-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets/blob/main/README.md"],
    [API_HOST, "get", "/repos/acme/widgets"],
    [API_HOST, "OPTIONS", "/repos/acme/widgets"],
    [API_HOST, "POST", "/repos/acme/widgets/pulls?x=1"],
    [API_HOST, "POST", "/repos/acme/widgets/pulls?"],
    [API_HOST, "Post", "/repos/acme/widgets/pulls"],
    [API_HOST, "DELETE", "/repos/acme/widgets"],
    [API_HOST, "POST", "/repos/Acme/Widgets/pulls"],
    [UPLOADS_HOST, "POST", "/repos/acme/widgets/releases/1/assets"],
    [UPLOADS_HOST, "GET", "/repos/acme/widgets/releases/1/assets"],
  ] as const)("%s %s %s is unmatched", (host, method, raw) => {
    expect(route(host, method, raw)).toEqual({ route: "unmatched", repository: "acme/widgets" });
  });

  it("GraphQL on the API host is its own route, whatever the method, query or case (B-6)", () => {
    for (const [m, raw] of [["POST", "/graphql"], ["GET", "/graphql?query=x"], ["POST", "/GraphQL"], ["POST", "/graphql/"]] as const) {
      expect(route(API_HOST, m, raw)).toEqual({ route: "graphql" });
    }
  });

  it("a path with no resolvable repository is unresolved", () => {
    expect(route(API_HOST, "GET", "/user")).toEqual({ route: "unresolved" });
    expect(route(UPLOADS_HOST, "POST", "/upload")).toEqual({ route: "unresolved" });
    expect(route(GITHUB_HOST, "GET", "/")).toEqual({ route: "unresolved" });
  });
});
