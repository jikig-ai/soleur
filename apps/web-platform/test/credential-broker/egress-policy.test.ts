// #11637 PR-3b1 (F73, F90, AC-B17, L-j): the egress policy, the one host normalizer and the request-target split.
// Synthesized repositories only.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it, vi } from "vitest";

import { isVendRestEndpoint, VEND_REST_ENDPOINTS } from "@/server/approval/canonical";
import {
  API_HOST,
  ARCHIVE_HOST,
  decodePercent,
  GITHUB_HOST,
  matchPolicy,
  MAX_REQUEST_TARGET_CHARS,
  normalizeHost,
  parseRequestTarget,
  READ_RULES,
  repositoryCaseTarget,
  resolveRepository,
  REST_WRITE_RULES,
  UPLOADS_HOST,
} from "@/server/credential-broker/egress-policy";
import { GITHUB_INJECT_HOSTS } from "@/server/credential-broker/inject-hosts";
import { stringLiteralSites } from "../approval/source-scan";
import { legacyDecodePercent } from "./legacy-decode-percent";

const SERVER = join(__dirname, "..", "..", "server", "credential-broker");
const target = (raw: string) => {
  const t = parseRequestTarget(raw);
  if (!t) throw new Error(`unparseable fixture ${raw}`);
  return t;
};

describe("host names", () => {
  it("are the inject-host tuple's entries, by name", () => {
    expect([GITHUB_HOST, API_HOST, UPLOADS_HOST, ARCHIVE_HOST]).toEqual([...GITHUB_INJECT_HOSTS]);
    expect(GITHUB_HOST).toBe("github.com");
    expect(API_HOST).toBe("api.github.com");
    expect(UPLOADS_HOST).toBe("uploads.github.com");
    expect(ARCHIVE_HOST).toBe("codeload.github.com");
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
  // Escalated review of #13848 (perf P2): the cap bounds the per-run decoding of the `_method` floor on agent bytes. It only
  // refuses more (a target over it is `request-target`), so it does not reopen the CLO 8.1 re-screen.
  it("refuses a target over MAX_REQUEST_TARGET_CHARS and admits one at the cap", () => {
    const at = "/repos/acme/widgets/issues?q=" + "a".repeat(MAX_REQUEST_TARGET_CHARS - "/repos/acme/widgets/issues?q=".length);
    expect(at.length).toBe(MAX_REQUEST_TARGET_CHARS);
    expect(parseRequestTarget(at)).not.toBeNull();
    expect(parseRequestTarget(at + "a")).toBeNull();
    expect(parseRequestTarget("/" + "%41a".repeat(MAX_REQUEST_TARGET_CHARS))).toBeNull();
  });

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
    [ARCHIVE_HOST, "/acme/widgets/tar.gz/refs/heads/main", "acme/widgets"],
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
    [ARCHIVE_HOST, "/acme"],
    [UPLOADS_HOST, "/acme/widgets"],
  ] as const)("%s %s cannot be resolved", (host, raw) => {
    expect(resolveRepository(host, target(raw).segments)).toBeNull();
  });
});

describe("repositoryCaseTarget (PR-3e, CTO E6; Guard 2 row 8)", () => {
  it.each([
    [API_HOST, "/repos/Acme/WIDGETS/contents/README.md?ref=Main", "/repos/acme/widgets/contents/README.md?ref=Main"],
    [API_HOST, "/repos/Acme/WIDGETS", "/repos/acme/widgets"],
    [API_HOST, "/repos/Acme/Widgets/", "/repos/acme/widgets/"],
    [API_HOST, "/repos/Acme/Widgets/contents/A%20B.md?", "/repos/acme/widgets/contents/A%20B.md?"],
    [GITHUB_HOST, "/Acme/Widgets.GIT/info/refs?service=git-upload-pack", "/acme/widgets.git/info/refs?service=git-upload-pack"],
    [ARCHIVE_HOST, "/Acme/Widgets/tar.gz/refs/heads/Feature-X", "/acme/widgets/tar.gz/refs/heads/Feature-X"],
  ] as const)("%s %s: only the owner and repo segments change", (host, sent, want) => {
    expect(repositoryCaseTarget(host, sent)).toBe(want);
    expect(repositoryCaseTarget(host, want)).toBe(want);
  });

  it.each([
    [API_HOST, "/repositories/4242/issues?page=2&Q=A"],
    [API_HOST, "/search/Issues?q=A"],
    [API_HOST, "/Repos/Acme/Widgets"],
    [API_HOST, "/repos/Ac%6De/Widgets"],
    [API_HOST, "not-a-target/Acme"],
  ] as const)("%s %s names no repository in its bytes: returned as sent", (host, sent) => {
    expect(repositoryCaseTarget(host, sent)).toBe(sent);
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
      ["archive-read", ARCHIVE_HOST, ["GET", "HEAD"]],
      ["upload-pack-advert", GITHUB_HOST, ["GET"]],
      ["upload-pack", GITHUB_HOST, ["POST"]],
      ["lfs-batch", GITHUB_HOST, ["POST"]],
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
    [ARCHIVE_HOST, "GET", "/acme/widgets/tar.gz/refs/heads/main", "archive-read"],
    [ARCHIVE_HOST, "GET", "/acme/widgets", "unmatched"],
    [GITHUB_HOST, "GET", "/acme/widgets.git/info/refs?service=git-upload-pack", "upload-pack-advert"],
    [GITHUB_HOST, "POST", "/acme/widgets.git/git-upload-pack", "upload-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets.git/info/refs?service=git-receive-pack", "receive-pack-advert"],
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs?service=git-receive-pack", "receive-pack-advert"],
    [GITHUB_HOST, "POST", "/acme/widgets.git/git-receive-pack", "receive-pack"],
    [API_HOST, "POST", "/repos/acme/widgets/pulls", "rest-write"],
    [API_HOST, "POST", "/repos/acme/widgets/issues/12/comments", "rest-write"],
  ] as const)("%s %s %s is %s", (host, method, raw, want) => {
    const m = route(host, method, raw);
    // A rest-write also carries the path it was matched and is hashed on (CTO R5).
    expect(m).toEqual({ route: want, repository: "acme/widgets", ...(want === "rest-write" ? { path: raw } : {}) });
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
    [API_HOST, "POST", "/repos/acme/widgets/Pulls"],
    [API_HOST, "POST", "/repos/Acme/Widgets/Pulls"],
    [UPLOADS_HOST, "POST", "/repos/acme/widgets/releases/1/assets"],
    [UPLOADS_HOST, "GET", "/repos/acme/widgets/releases/1/assets"],
  ] as const)("%s %s %s is unmatched", (host, method, raw) => {
    expect(route(host, method, raw)).toEqual({ route: "unmatched", repository: "acme/widgets" });
  });

  // Review of #13848 (quality P2-b, CTO R5): `gh` builds the path from the remote's case. Only the owner and repo segments are
  // lowercased, for matching and for the hashed path; every other segment stays byte-exact.
  it.each([
    ["/repos/Acme/Widgets/pulls", "/repos/acme/widgets/pulls"],
    ["/repos/ACME/widgets/issues/7/comments", "/repos/acme/widgets/issues/7/comments"],
    ["/repos/acme/widgets/pulls", "/repos/acme/widgets/pulls"],
  ] as const)("POST %s is a rest-write whose path is %s", (raw, path) => {
    expect(route(API_HOST, "POST", raw)).toEqual({ route: "rest-write", repository: "acme/widgets", path });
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

  // PR-3e (CTO E8): GitHub's Link header names page 2 of a list by the repository's id.
  it.each([
    ["GET", "/repositories/4242/issues?page=2", "4242", false],
    ["HEAD", "/repositories/4242", "4242", false],
    ["PATCH", "/repositories/4242", "4242", false],
    ["GET", "/repositories/9007199254740991/", "9007199254740991", false],
    ["GET", "/repositories/4242/compare/main...evil:main", "4242", true],
    ["GET", "/repositories/4242/Compare/evil%3amain...main", "4242", true],
    ["GET", "/repositories/4242/contents/a:b", "4242", false],
  ] as const)("%s %s is repository-id %s, cross-repository %s", (method, raw, id, crossRepository) => {
    expect(route(API_HOST, method, raw)).toEqual({ route: "repository-id", id, crossRepository });
  });

  it.each(["/repositories", "/repositories/", "/repositories/0", "/repositories/04242", "/repositories/4242x", "/repositories/%34242", "/repositories/-1", `/repositories/1${"0".repeat(16)}`, "/Repositories/4242", "/x/repositories/4242"])(
    "GET %s is unresolved: not the id route",
    (raw) => {
      expect(route(API_HOST, "GET", raw)).toEqual({ route: "unresolved" });
    },
  );

  it("the id route is the API host's alone", () => {
    expect(route(UPLOADS_HOST, "GET", "/repositories/4242/releases")).toEqual({ route: "unresolved" });
    expect(route(GITHUB_HOST, "GET", "/repositories/4242")).toEqual({ route: "unmatched", repository: "repositories/4242" });
    expect(route(ARCHIVE_HOST, "GET", "/repositories/4242/zip/main")).toEqual({ route: "archive-read", repository: "repositories/4242" });
  });
});

// ---------------------------------------------------------------------------------------------------------------------------
// Review of #13848 (perf P1, security S1, structural B16, quality P1-c): CPU budgets and the invisible-character class.
// ---------------------------------------------------------------------------------------------------------------------------

describe("the host normalizer's CPU budget (review #13848 perf P1)", () => {
  it.each([
    ["a colon run", ":".repeat(100_000) + "x"],
    ["`:1` repeated", ":1".repeat(50_000) + "x"],
    ["a long userinfo before an inject host", "x".repeat(100_000) + "@api.github.com"],
  ])("a 100k-char host (%s) fails closed as host-spelling, unread (the 1,024-char cap)", (_name, raw) => {
    // testdesign F4: no wall-clock bound. The cap returns before the name is read; the port strip's linearity is the
    // over-1,024 test's and the port-strip rows' to pin, by value.
    expect(normalizeHost(raw)).toEqual({ kind: "host-spelling" });
  });

  it("a raw name over 1,024 chars is host-spelling, never passthrough; up to 1,024 is read as before", () => {
    expect(normalizeHost("a".repeat(1025))).toEqual({ kind: "host-spelling" });
    expect(normalizeHost(`${"x".repeat(1011)}@api.github.com`)).toEqual({ kind: "host-spelling" }); // 1,026 chars
    expect(normalizeHost("a".repeat(1024))).toEqual({ kind: "other" });
    expect(normalizeHost(`${"x".repeat(1009)}@api.github.com`)).toEqual({ kind: "host-spelling" }); // 1,024 chars, via the fold
  });

  it.each([
    ["api.github.com:1:2:3", "host-spelling"],
    ["api.github.com:", "host-spelling"],
    ["api.github.com::", "host-spelling"],
    ["api.github.com:443:", "host-spelling"],
    ["api.github.com:x:1", "other"],
    ["api.github.com1:2", "other"],
    ["api.github.com12", "other"],
  ] as const)("the port strip cuts every trailing [0-9:] run at its first colon: %j is %s", (raw, kind) => {
    expect(normalizeHost(raw)).toEqual({ kind });
  });
});

describe("egress-policy.ts source (quality P1-c, cq-regex-unicode-separators-escape-only)", () => {
  it("holds no raw invisible or separator code point: the fold's character class is written with escapes", () => {
    const src = readFileSync(join(SERVER, "egress-policy.ts"), "utf8");
    expect(src.match(/[\u00ad\u200b-\u200f\u2028\u2029\u2060\ufeff]/g) ?? []).toEqual([]);
  });

  it.each([
    ["a soft hyphen", "api.git\u00adhub.com"],
    ["a zero-width space", "api.git\u200bhub.com"],
    ["a right-to-left mark", "api.git\u200fhub.com"],
    ["a word joiner", "api.git\u2060hub.com"],
    ["a byte-order mark", "\ufeffapi.github.com"],
  ])("the fold still removes %s: an inject host spelled with one is host-spelling", (_name, raw) => {
    expect(normalizeHost(raw)).toEqual({ kind: "host-spelling" });
  });
});

/** The pre-review decoder (one regex callback and one TextDecoder per run), kept as the equivalence oracle. */
const decodePercentReference = legacyDecodePercent;

describe("decodePercent: one byte-level pass (review #13848 perf P2, security S1)", () => {
  it.each([
    "",
    "plain text, no escapes",
    "%41%42%43",
    "a%2Fb%2fc",
    "%25252541",
    "%zz%4%%41%",
    "%C3%A9t%C3%A9",
    "%E2%82%AC and %F0%9F%98%80",
    "%C3",
    "%C3x",
    "%E2%82",
    "%E2%82%C2%AC",
    "%80%81%FF",
    "caf\u00e9 %C3%A9",
    "\u00ff\u00fe%41",
    "x".repeat(50) + "%41".repeat(50),
    "%ED%A0%80",
    "%C0%AF",
  ])("decodes %j exactly as the pre-review decoder did", (s) => {
    expect(decodePercent(s)).toBe(decodePercentReference(s));
  });

  it("a decoded byte-order mark is kept as U+FEFF (the old decoder dropped one at the start of each run)", () => {
    expect(decodePercent("%EF%BB%BFx")).toBe("\ufeffx");
    expect(decodePercent("a%EF%BB%BF%EF%BB%BFb")).toBe("a\ufeff\ufeffb");
  });

  it("a text with no `%` is returned as it is (the same string)", () => {
    const s = "no escapes here +++";
    expect(decodePercent(s)).toBe(s);
  });

  // testdesign F6: the property, not elapsed time (a wall-clock bound failed on the correct decoder under load). One pass is
  // one UTF-8 decode for the whole text; the regex-callback decoder made one per escape run (about 786k here).
  it("3 MiB of `%41a` decodes with exactly one TextDecoder.decode call (the regex-callback decoder made one per run)", () => {
    const spy = vi.spyOn(TextDecoder.prototype, "decode");
    try {
      // Control: the pre-review decoder, on a short text of the same shape, decodes once per run, so this count discriminates.
      decodePercentReference("%41a".repeat(64));
      expect(spy.mock.calls.length).toBe(64);
      spy.mockClear();
      const s = "%41a".repeat((3 * 1024 * 1024) / 4);
      const out = decodePercent(s);
      expect(spy).toHaveBeenCalledTimes(1);
      expect(out.length).toBe(s.length / 2);
      expect(out.slice(0, 6)).toBe("AaAaAa");
    } finally {
      spy.mockRestore();
    }
  });
});

describe("compare across the fork network (review #13848 security S3)", () => {
  const route = (method: string, raw: string) => matchPolicy(API_HOST, method, target(raw));

  it.each([
    "/repos/acme/widgets/compare/main...evil:other:main",
    "/repos/acme/widgets/compare/main...evil:main",
    "/repos/acme/widgets/compare/evil:main...main",
    "/repos/acme/widgets/compare/main...evil%3Amain",
    "/repos/acme/widgets/compare/main...evil%3amain",
    "/repos/acme/widgets/Compare/main...evil:main",
    "/repos/acme/widgets/%63ompare/main...evil:main",
  ])("GET %s names a head in another repository: cross-repository, never rest-read", (raw) => {
    expect(route("GET", raw)).toEqual({ route: "cross-repository", repository: "acme/widgets" });
    expect(route("HEAD", raw)).toEqual({ route: "cross-repository", repository: "acme/widgets" });
  });

  it.each(["/repos/acme/widgets/compare/main...feature", "/repos/acme/widgets/compare/v1.0...v2.0?per_page=1", "/repos/acme/widgets/contents/a:b", "/repos/acme/widgets/git/ref/heads/a:b"])(
    "must-pass: GET %s is still a rest-read (only a compare head may name another repository)",
    (raw) => {
      expect(route("GET", raw)).toEqual({ route: "rest-read", repository: "acme/widgets" });
    },
  );
});
