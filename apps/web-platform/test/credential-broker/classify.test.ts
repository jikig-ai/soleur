// #11637 PR-3b1 (F73, F84, F86, F97; AC-A8, AC-B14, AC-B15, AC-L7, L-j): the pure raw-request classifier. Synthesized
// repositories, shas and packs only.
import { createHash } from "node:crypto";
import { deflateRawSync, gzipSync } from "node:zlib";
import { describe, expect, it, vi } from "vitest";

import {
  bindHost,
  classifyRequest,
  type ClassifyInput,
  decodeGzipMember,
  FORWARD_STRIPPED_HEADERS,
  headerValues,
  isMethodOverrideQuery,
  METHOD_OVERRIDE_HEADERS,
  normalizeHeaderName,
  STRIPPED_HEADERS,
  structuralRefusal,
} from "@/server/credential-broker/classify";
import { API_HOST, ARCHIVE_HOST, decodePercent, GITHUB_HOST, INVISIBLE_CHARS, UPLOADS_HOST } from "@/server/credential-broker/egress-policy";
import { legacyDecodePercent } from "./legacy-decode-percent";
import type { CarrierCapabilities } from "@/server/credential-broker/intercept-contract";
import { VEND_REASONS } from "@/server/credential-broker/vend-audit-keys";
import { VEND_BODY_CAP_BYTES } from "@/server/credential-broker/vend-limits";

type Headers = ClassifyInput["headers"];
const ALLOWED = ["acme/widgets"] as const;
const enc = (s: string) => new Uint8Array(Buffer.from(s, "latin1"));
const EMPTY = new Uint8Array(0);
const JSON_CT: Headers = [["Content-Type", "application/json"]];
const SHA = (c: string) => c.repeat(40);
const pkt = (s: string) => `${(s.length + 4).toString(16).padStart(4, "0")}${s}`;
const PACK = "PACK\x00\x00\x00\x02\x00\x00\x00\x00synthesized";
const pushBody = (opts: { caps?: string; options?: string[]; updates?: number } = {}) => {
  const caps = opts.caps ?? "report-status side-band-64k";
  const n = opts.updates ?? 1;
  let s = "";
  for (let i = 0; i < n; i++) {
    const line = `${SHA("a")} ${SHA(String.fromCharCode(98 + i))} refs/heads/feat-${i}`;
    s += pkt(i === 0 ? `${line}\0${caps}\n` : `${line}\n`);
  }
  s += "0000";
  if (opts.options) s += opts.options.map((o) => pkt(`${o}\n`)).join("") + "0000";
  return s + PACK;
};

const req = (over: Partial<ClassifyInput>): ClassifyInput => ({
  method: "GET",
  host: API_HOST,
  requestTarget: "/repos/acme/widgets",
  headers: [],
  body: EMPTY,
  ...over,
});
const OWN_ID = 4242;
/** The session's default branch. Not `main`, so a check of the names `main` and `master` alone reds (#14893, Guard 4 row 5). */
const TRUNK = "trunk";
const classify = (over: Partial<ClassifyInput>, repositories: readonly string[] = ALLOWED, ids: readonly number[] = [OWN_ID], defaultBranch: string | null = TRUNK) =>
  classifyRequest(req(over), repositories, ids, defaultBranch);
const FORWARD = { outcome: "forward", class: "read" };
const deny = (reason: string, subreason?: string) => (subreason ? { outcome: "deny", reason, subreason } : { outcome: "deny", reason });

describe("header names", () => {
  it("normalize by lowercasing, `_` to `-` and trimming", () => {
    expect(normalizeHeaderName("  X_HTTP_Method_Override ")).toBe("x-http-method-override");
    expect(headerValues([["Content_Type", "a"], ["content-type", "b"], ["X", "c"]], "Content-Type")).toEqual(["a", "b"]);
  });

  // CTO, review of PR #14745: no second identity travels beside the token. `Authorization` is the adapter's to replace.
  it("STRIPPED_HEADERS is exactly the other identity headers and the replay key, frozen", () => {
    expect([...STRIPPED_HEADERS]).toEqual(["proxy-authorization", "cookie", "x-github-otp", "idempotency-key", "x-idempotency-key"]);
    expect(Object.isFrozen(STRIPPED_HEADERS)).toBe(true);
    expect([...METHOD_OVERRIDE_HEADERS]).toEqual(["x-http-method-override", "x-http-method", "x-method-override"]);
  });
});

describe("bindHost (AC-B15, rows 6, 12, 38)", () => {
  const ALL: CarrierCapabilities = { connect: true, sni: true, duplicateHeaders: true };
  const NONE: CarrierCapabilities = { connect: false, sni: false, duplicateHeaders: false };
  const named = (host: string, connectTarget: string | null, sni: string | null, headers: Headers = [["Host", host]]) => ({ host, connectTarget, sni, headers });

  it("binds when every declared name is present and all agree", () => {
    expect(bindHost(named("api.github.com", "api.github.com:443", "api.github.com"), ALL)).toEqual({ kind: "bound", host: API_HOST });
    expect(bindHost(named("API.GITHUB.COM", "api.github.com:443", "api.github.com.", [["host", "api.github.com:443"]]), ALL)).toEqual({ kind: "bound", host: API_HOST });
    expect(bindHost(named("github.com", null, null, []), NONE)).toEqual({ kind: "bound", host: GITHUB_HOST });
  });

  it("passes through when no carrier name is an inject host in any spelling", () => {
    expect(bindHost(named("example.com", "example.com:443", "example.com"), ALL)).toEqual({ kind: "passthrough" });
    // The Host header alone never makes a request governed: the carrier connects to `host`.
    expect(bindHost(named("example.com", null, null, [["Host", "api.github.com"]]), NONE)).toEqual({ kind: "passthrough" });
    // A declared name that is missing on a non-inject request still passes through.
    expect(bindHost(named("example.com", null, null), ALL)).toEqual({ kind: "passthrough" });
  });

  it.each([
    ["host vs SNI", named("api.github.com", "api.github.com:443", "github.com")],
    ["host vs CONNECT", named("api.github.com", "codeload.github.com:443", "api.github.com")],
    ["inject vs other", named("api.github.com", "example.com:443", "api.github.com")],
    ["other host, inject SNI", named("example.com", "example.com:443", "api.github.com", [["Host", "example.com"]])],
    ["declared CONNECT missing", named("api.github.com", null, "api.github.com")],
    ["declared SNI missing", named("api.github.com", "api.github.com:443", null)],
    ["duplicate Host", named("api.github.com", "api.github.com:443", "api.github.com", [["Host", "api.github.com"], ["host", "api.github.com"]])],
    ["no Host header", named("api.github.com", "api.github.com:443", "api.github.com", [])],
    ["Host header differs", named("api.github.com", "api.github.com:443", "api.github.com", [["Host", "github.com"]])],
    ["Host header other", named("api.github.com", "api.github.com:443", "api.github.com", [["Host", "example.com"]])],
  ])("%s is host-mismatch", (_n, r) => {
    expect(bindHost(r, ALL)).toEqual({ kind: "deny", reason: "invalid-action", subreason: "host-mismatch" });
  });

  it("without duplicateHeaders a missing Host header is accepted, two are not", () => {
    expect(bindHost(named("api.github.com", null, null, []), NONE)).toEqual({ kind: "bound", host: API_HOST });
    expect(bindHost(named("api.github.com", null, null, [["Host", "api.github.com"], ["Host", "api.github.com"]]), NONE)).toEqual({
      kind: "deny",
      reason: "invalid-action",
      subreason: "host-mismatch",
    });
  });

  it.each([
    named("api.github.com:8443", "api.github.com:8443", "api.github.com"),
    named("api.github.com", "api.github.com:0443", "api.github.com"),
    named("api.github.com", "api.github.com:443", "api.github.com.:443"),
    named("user@api.github.com", null, null, []),
    named("example.com", "example.com:443", "ａｐｉ.github.com"),
    named("api.github.com", "api.github.com:443", "api.github.com", [["Host", "api.github.com:8443"]]),
  ])("a non-canonical inject spelling is host-spelling, never passthrough (%#)", (r) => {
    const caps = r.connectTarget === null ? NONE : ALL;
    expect(bindHost(r, caps)).toEqual({ kind: "deny", reason: "not-allowlisted", subreason: "host-spelling" });
  });
});

describe("isMethodOverrideQuery (AC-A8)", () => {
  it.each([
    "_method=PUT",
    "a=1&_method=DELETE",
    "_METHOD=put",
    "x[_method]=PUT",
    "[_method]=PUT",
    "_method[]=PUT",
    "%5Fmethod=PUT",
    "%5fmethod=PUT",
    "_m%65thod=PUT",
    "%255Fmethod=PUT",
    "%25255Fmethod=PUT",
    "%255Fmethod%25zz=PUT",
    "x_method=PUT",
    "_methodx=PUT",
    "-method=PUT",
    ".method=PUT",
    "%EF%BC%BFmethod=PUT", // fullwidth low line, NFKC to "_"
    "＿method=PUT",
    "a=_method",
    // CLO C2 (review of #13848 fix round 2): an invisible character splitting the name is removed, as the host fold removes it.
    "_meth%EF%BB%BFod=DELETE", // a byte-order mark
    "_meth%E2%80%8Bod=DELETE", // a zero-width space
    "_meth%C2%ADod=DELETE", // a soft hyphen
    "_meth%E2%81%A0od=DELETE", // a word joiner
    "_meth%E2%80%8Fod=DELETE", // a right-to-left mark
    "%EF%BB%BF_method=x",
    "_%EF%BB%BFmethod=x",
    // ... and the removal never refuses less: an invisible character as the only prefix still reads as `[^a-z0-9]+method`.
    "%E2%80%8Bmethod=PUT",
    "%EF%BB%BFmethod=PUT",
    // CLO counsel review of #13848 (C1): an invisible-only prefix plus a byte-order mark opening an escape run inside the
    // name. The e3e5bfe310 decoder dropped that mark per run and saw a prefixed `method`; both newer forms missed it.
    "%E2%80%8Bme%EF%BB%BFthod=x",
    "%C2%ADm%EF%BB%BFethod=x",
    "-me%EF%BB%BFthod%EF%BB%BF%EF%BB%BFx=1",
    "%E2%80%8Bme%25EF%25BB%25BFthod=x",
    // Escalated review of #13848 (test-design F1): shapes the BOM corpus never reached, one per shared step all three readings
    // use. A later segment after `;` or `&` (the split), a fullwidth `m` (NFKC), and `_` nested 4, 6 and 8 deep (the 8 rounds).
    "a=1;-method=PUT",
    "a=1&-method=PUT",
    "-%EF%BD%8Dethod=x",
    "%2525255Fmethod=x",
    "%25252525255Fmethod=x",
    "%252525252525255Fmethod=x",
    // Escalated review of #13848 (structural map row 4): a query key named after an override header, in any case or with `_`.
    "x-http-method-override=DELETE",
    "X-Http-Method-Override=post",
    "a=1&x-method-override=PATCH",
    "x-http-method=PUT",
  ])("%j is an override", (q) => {
    for (const method of ["POST", "PATCH", "get", ""]) expect(isMethodOverrideQuery(q, method), method).toBe(true);
    // PR-3e (CTO E13, CLO L2): on a read only a value may hold the word, and of this list only `a=_method` does.
    for (const method of ["GET", "HEAD"]) expect(isMethodOverrideQuery(q, method), method).toBe(q !== "a=_method");
  });

  // PR-3e (CTO E13; CLO L2.3, L2.4): a server takes an override from a parameter's name, never from its value.
  it.each([
    "_method=x",
    "x[_method]=x",
    "%5Fmethod=x",
    "a%3D_method=DELETE",
    "q=1%26_method=DELETE",
    "q=1%26x_method=DELETE",
    "q=a%26_method%3DDELETE",
    "q=a%3B_method%3Dx",
    "a=1&x_method=x",
    "%255Fmethod=x",
    "a%253D_method=DELETE",
    "q=1%2526_method=DELETE",
    "_meth%EF%BB%BFod=x",
    "_meth%E2%80%8Bod=x",
    "a%3D_meth%E2%80%8Bod=x",
    "a%3D%E2%80%8B_me%EF%BB%BFthod=x",
    "payment_method=1",
    "q=x&_method",
  ])("a GET or HEAD with %j, the word in a key, is an override", (q) => {
    for (const method of ["GET", "HEAD", "POST"]) expect(isMethodOverrideQuery(q, method), method).toBe(true);
  });

  it.each([
    "q=payment_method",
    "ref=fix/request_method",
    "ref=fix%2Frequest_method",
    "path=app/models/payment_method.rb",
    "q=REQUEST_METHOD+repo:acme/widgets",
    "q=%5Fmethod",
    "q=a=_method",
    "q=_meth%E2%80%8Bod",
    "a%3Db=_method",
    "per_page=1&q=x_method&page=2",
  ])("a GET or HEAD with %j, the word in a value only, passes; any other method is still refused", (q) => {
    for (const method of ["GET", "HEAD"]) expect(isMethodOverrideQuery(q, method), method).toBe(false);
    for (const method of ["POST", "PUT", "PATCH", "DELETE", "get", "Head", "GET "]) expect(isMethodOverrideQuery(q, method), method).toBe(true);
  });

  it.each(["per_page=100&page=2", "state=open&sort=updated", "method=GET", "q=methodology", "service=git-upload-pack", "ref=feat%2Fx", ""])(
    "%j passes",
    (q) => {
      for (const method of ["GET", "HEAD", "POST"]) expect(isMethodOverrideQuery(q, method), method).toBe(false);
    },
  );

  // CLO counsel review of #13848 (C1): the refusal set may only grow. A word-for-word copy of the e3e5bfe310 reading (one
  // TextDecoder per escape run, which drops a byte-order mark opening the run) is the floor: whatever it refuses, HEAD refuses.
  // PR-3e (CLO L2.5) allows one exception, on a GET or HEAD: `_method` in values only, under every reading. The test computes
  // it with its own copy of the rule, so a wider exception in classify.ts reds.
  const readWith = (decode: (s: string) => string) => (q: string): string => {
    let s = q.replace(/\+/g, " ");
    for (let i = 0; i < 8; i++) {
      const d = decode(s);
      if (d === s) break;
      s = d;
    }
    return s.normalize("NFKC").toLowerCase();
  };
  const legacyRead = readWith(legacyDecodePercent);
  const newerRead = readWith(decodePercent);
  const bareRead = (q: string): string => newerRead(q).replace(INVISIBLE_CHARS, "");
  const key = (part: string): string => part.split("=")[0] ?? "";
  const prefixed = (form: string): boolean => form.split(/[&;]/).some((part) => /^[^a-z0-9]+method(?![a-z0-9_])/.test(key(part)));
  const refusedBy = (read: (q: string) => string, q: string): boolean => read(q).includes("_method") || prefixed(read(q));
  const legacyRefuses = (q: string): boolean => refusedBy(legacyRead, q);
  const newerRefuses = (q: string): boolean => refusedBy(newerRead, q) || refusedBy(bareRead, q);
  const onlyInValues = (q: string): boolean =>
    [legacyRead, newerRead, bareRead].every(
      (read) => !prefixed(read(q)) && !read(q).split(/[&;]/).some((part) => key(part).includes("_method")) && !q.split(/[&;]/).some((part) => read(key(part)).includes("_method")),
    );

  it("refuses every query the e3e5bfe310 version refused (differential, targeted corpus)", () => {
    // `%` alone as a prefix splices across rounds: `%%EF%BB%BF5Fmethod` is `_method` only once the mark is dropped.
    const prefixes = ["", "%", "%E2%80%8B", "%C2%AD", "%E2%81%A0", "%E2%80%8F", "-", "_", "%EF%BB%BF"];
    const inserts = ["", "%EF%BB%BF", "%EF%BB%BF%EF%BB%BF", "%25EF%25BB%25BF", "%41%EF%BB%BF", "%E2%80%8B"];
    const tails = ["", "x", "=1", "%EF%BB%BF%EF%BB%BFx", "_", "&a=1"];
    const word = "method";
    const lost: string[] = [];
    let legacyRefused = 0;
    let legacyOnly = 0;
    for (const p1 of prefixes)
      for (const p2 of prefixes)
        for (let cut = 0; cut <= word.length; cut++)
          for (const ins of inserts)
            for (const t of tails) {
              const q = p1 + p2 + word.slice(0, cut) + ins + word.slice(cut) + t;
              if (!legacyRefuses(q)) continue;
              legacyRefused++;
              if (!newerRefuses(q)) legacyOnly++;
              if (!isMethodOverrideQuery(q, "POST") || (!isMethodOverrideQuery(q, "GET") && !onlyInValues(q))) lost.push(q);
            }
    expect(legacyRefused).toBeGreaterThan(1000); // the corpus exercises the floor, not an empty set
    // ... and reaches queries ONLY the legacy reading refuses, so deleting that reading from classify.ts reds this test.
    expect(legacyOnly).toBeGreaterThan(100);
    expect(lost.slice(0, 5)).toEqual([]);
  });

  // The corpus above puts the word in a key only. These prefixes put it behind a value, a decoded `&` and a decoded `=`.
  it.each(["a=", "q=1%26", "a%3D"])("a GET or HEAD behind %j: excused exactly when the word is in values only (differential)", (outer) => {
    const wrong: string[] = [];
    let excused = 0;
    let refused = 0;
    for (const mid of ["", "b=", "%62%3D"])
      for (const p of ["_", "%5F", "%255F", "x_", "-", "%E2%80%8B_", "%EF%BB%BF_", "_%EF%BB%BF"])
        for (let cut = 0; cut <= "method".length; cut++)
          for (const ins of ["", "%EF%BB%BF", "%25EF%25BB%25BF", "%E2%80%8B"])
            for (const t of ["", "x", "=1", "%3D1", "&a=1", "&x_method=1", "%26_method"]) {
              const q = `${outer}${mid}${p}${"method".slice(0, cut)}${ins}${"method".slice(cut)}${t}`;
              if (!legacyRefuses(q) && !newerRefuses(q)) continue;
              const excuse = onlyInValues(q);
              if (excuse) excused++;
              else refused++;
              for (const method of ["GET", "HEAD"]) if (isMethodOverrideQuery(q, method) === excuse) wrong.push(`${method} ${q}`);
              if (!isMethodOverrideQuery(q, "POST")) wrong.push(`POST ${q}`);
            }
    expect(wrong.slice(0, 5)).toEqual([]);
    expect(excused).toBeGreaterThan(200);
    expect(refused).toBeGreaterThan(200);
  });
});

describe("structuralRefusal (step 3: request-target, method-override, content-type)", () => {
  const s = (requestTarget: string, headers: Headers = [], method = "POST") => structuralRefusal({ method, requestTarget, headers });
  const MO = { reason: "invalid-action", subreason: "method-override" };

  it("a canonical request with no override passes", () => {
    expect(s("/repos/acme/widgets?per_page=100", [["Accept", "application/json"]])).toBeNull();
    expect(s("/repos/acme/widgets/pulls", JSON_CT)).toBeNull();
  });

  it("a non-canonical request-target is request-target", () => {
    expect(s("/repos/acme/widgets/../../victim/r")).toEqual({ reason: "invalid-action", subreason: "request-target" });
    expect(s("*")).toEqual({ reason: "invalid-action", subreason: "request-target" });
  });

  it.each([
    "X-HTTP-Method-Override",
    "X-HTTP-Method",
    "X-Method-Override",
    "x-http-method-override",
    "X_HTTP_METHOD_OVERRIDE",
    "  X-Http-Method-Override  ",
    "x_method_override",
    "X-HTTP-METHOD",
  ])("the header %j is method-override", (name) => {
    expect(s("/repos/acme/widgets/pulls", [["Content-Type", "application/json"], [name, "PUT"]])).toEqual(MO);
  });

  it("a `_method` query is method-override", () => {
    expect(s("/repos/acme/widgets/pulls?_method=PUT")).toEqual(MO);
    expect(s("/repos/acme/widgets/pulls?x%5B_method%5D=PUT")).toEqual(MO);
    expect(s("/repos/acme/widgets/pulls?x%5B_method%5D=PUT", [], "GET")).toEqual(MO);
  });

  it("`_method` in a query value refuses a write only; an override header refuses a read too", () => {
    const search = "/search/code?q=payment_method";
    expect(s(search)).toEqual(MO);
    for (const method of ["GET", "HEAD"]) {
      expect(s(search, [], method)).toBeNull();
      expect(s(search, [["X-HTTP-Method-Override", "DELETE"]], method)).toEqual(MO);
    }
  });

  it("a Content-Type value with a comma (merged duplicates) is content-type", () => {
    expect(s("/repos/acme/widgets/pulls", [["Content-Type", "application/json, text/plain"]])).toEqual({ reason: "invalid-action", subreason: "content-type" });
    expect(s("/repos/acme/widgets/pulls", [["content_type", "application/json,application/json"]])).toEqual({ reason: "invalid-action", subreason: "content-type" });
  });
});

describe("classifyRequest: GraphQL and the allowlist (B-6, L-j, rows 5, 10, 17, 42)", () => {
  it.each([
    ["POST", "/graphql", '{"query":"mutation { addComment(input:{}) { clientMutationId } }"}', "graphql-write"],
    ["POST", "/graphql", '{"query":"query { viewer { login } }"}', "graphql-field"],
    ["GET", "/graphql?query=%7Bviewer%7Blogin%7D%7D", "", "graphql-form"],
  ])("%s %s %s is graphql-refused / %s", (method, requestTarget, body, subreason) => {
    expect(classify({ method, requestTarget, headers: JSON_CT, body: enc(body) })).toEqual({ ...deny("graphql-refused", subreason), class: "graphql" });
  });

  // #14892 PR 4: only this one request shape reaches the read check. gh sends the feature header with this value.
  describe("a GraphQL read", () => {
    const body = enc('{"query":"{ repository(owner: \\"acme\\", name: \\"widgets\\") { pullRequest(number: 1) { number } } }"}');
    const send = (over: Partial<ClassifyInput>) => classify({ method: "POST", requestTarget: "/graphql", headers: JSON_CT, body, ...over });
    const FORM = { ...deny("graphql-refused", "graphql-form"), class: "graphql" };

    it.each<[string, Headers]>([
      ["JSON", JSON_CT],
      ["gh's own headers", [["Content-Type", "application/json; charset=utf-8"], ["GraphQL-Features", "merge_queue"]]],
    ])("with %s injects the new text, never the client's", (_what, headers) => {
      const c = send({ headers });
      expect(c).toEqual({ outcome: "inject", class: "graphql", body: expect.any(Uint8Array) });
      const text = Buffer.from((c as { body: Uint8Array }).body).toString("utf8");
      expect(text).toContain("followRenames: false");
      expect(text).not.toBe(Buffer.from(body).toString("utf8"));
    });

    it.each<[string, Partial<ClassifyInput>]>([
      ["a GET", { method: "GET" }],
      ["a PUT", { method: "PUT" }],
      ["a method in small letters", { method: "post" }],
      ["a query string", { requestTarget: "/graphql?x=1" }],
      ["an empty query string", { requestTarget: "/graphql?" }],
      ["a slash at the end", { requestTarget: "/graphql/" }],
      ["another case", { requestTarget: "/GraphQL" }],
      ["an escape", { requestTarget: "/%67raphql" }],
      ["no content type", { headers: [] }],
      ["another content type", { headers: [["Content-Type", "application/graphql"]] }],
      ["two content types", { headers: [...JSON_CT, ...JSON_CT] }],
      ["gzip", { headers: [...JSON_CT, ["Content-Encoding", "gzip"]], body: new Uint8Array(gzipSync(body)) }],
      ["a content encoding that changes nothing", { headers: [...JSON_CT, ["Content-Encoding", "identity"]] }],
      ["another feature", { headers: [...JSON_CT, ["GraphQL-Features", "sub_issues"]] }],
      ["one feature more", { headers: [...JSON_CT, ["GraphQL-Features", "merge_queue,sub_issues"]] }],
      ["the feature header twice, the second in another spelling", { headers: [...JSON_CT, ["GraphQL-Features", "merge_queue"], ["graphql_features", "issue_types"]] }],
    ])("%s is graphql-form", (_what, over) => {
      expect(send(over)).toEqual(FORM);
    });

    it("the session's repositories decide", () => {
      expect(classify({ method: "POST", requestTarget: "/graphql", headers: JSON_CT, body }, ["acme/other"])).toEqual({ ...deny("graphql-refused", "graphql-repository"), class: "graphql" });
    });
  });

  it.each([
    [API_HOST, "POST", "/repos/victim/r/pulls"],
    [GITHUB_HOST, "GET", "/victim/r.git/info/refs?service=git-receive-pack"],
    [GITHUB_HOST, "POST", "/victim/r.git/git-receive-pack"],
    [GITHUB_HOST, "POST", "/victim/r.git/info/lfs/objects/batch"],
    [UPLOADS_HOST, "GET", "/repos/victim/r/releases/1/assets"],
    // The wiki is its own repository: allowlisting acme/widgets does not allow acme/widgets.wiki.
    [GITHUB_HOST, "GET", "/acme/widgets.wiki.git/info/refs?service=git-receive-pack"],
  ] as const)("%s %s %s is not-allowlisted / outside-allowlist", (host, method, requestTarget) => {
    const r = classify({ host, method, requestTarget, headers: JSON_CT, body: enc(method === "POST" ? "{}" : "") });
    expect(r).toMatchObject(deny("not-allowlisted", "outside-allowlist"));
  });

  // #13871 (CTO G1): unresolvable from the exact bytes. The same refusal; the subreason picks the CPO P-b text.
  it.each([
    [API_HOST, "POST", "/user/repos"],
    [API_HOST, "PATCH", "/repositories/4242"],
    [API_HOST, "get", "/user"],
    [ARCHIVE_HOST, "GET", "/acme"],
    [UPLOADS_HOST, "POST", "/upload"],
  ] as const)("%s %s %s is not-allowlisted / no-repository, class unknown", (host, method, requestTarget) => {
    const r = classify({ host, method, requestTarget, headers: JSON_CT, body: enc(method === "POST" ? "{}" : "") });
    expect(r).toEqual({ ...deny("not-allowlisted", "no-repository"), class: "unknown" });
  });

  it("the wiki is allowed when the session holds it", () => {
    const r = classify({ host: GITHUB_HOST, requestTarget: "/acme/widgets.wiki.git/info/refs?service=git-upload-pack" }, ["acme/widgets.wiki"]);
    expect(r).toEqual({ outcome: "inject", class: "read", repository: "acme/widgets.wiki" });
  });

  it("the allowlist is compared case-insensitively", () => {
    expect(classify({ requestTarget: "/repos/ACME/Widgets" }, ["Acme/widgets"])).toEqual({ outcome: "inject", class: "read", repository: "acme/widgets" });
  });

  it("a session with two repositories reads either one (review #13848 testdesign: `some`, never a first-element or `every` test)", () => {
    const two = ["acme/widgets", "acme/other"];
    expect(classify({ requestTarget: "/repos/acme/other/issues" }, two)).toEqual({ outcome: "inject", class: "read", repository: "acme/other" });
    expect(classify({ requestTarget: "/repos/acme/widgets/issues" }, two)).toEqual({ outcome: "inject", class: "read", repository: "acme/widgets" });
    expect(classify({ requestTarget: "/repos/acme/third/issues" }, two)).toEqual(FORWARD);
    expect(classify({ method: "POST", requestTarget: "/repos/acme/third/pulls", headers: JSON_CT, body: enc("{}") }, two)).toMatchObject(deny("not-allowlisted", "outside-allowlist"));
  });

  it("a compare whose head names another repository never injects: it forwards (review #13848 security S3; PR-3e E1)", () => {
    for (const requestTarget of ["/repos/acme/widgets/compare/main...evil:other:main", "/repos/acme/widgets/compare/main...evil%3Amain"]) {
      expect(classify({ requestTarget }), requestTarget).toEqual(FORWARD);
      expect(classify({ requestTarget, body: enc("x") }), requestTarget).toEqual({ ...deny("not-allowlisted", "outside-allowlist"), class: "read" });
    }
    expect(classify({ requestTarget: "/repos/acme/widgets/compare/main...feature" })).toEqual({ outcome: "inject", class: "read", repository: "acme/widgets" });
  });

  it("an empty allowlist injects nothing", () => {
    expect(classify({}, [])).toEqual(FORWARD);
    expect(classify({ requestTarget: `/repositories/${OWN_ID}/issues` }, [], [])).toEqual(FORWARD);
    expect(classify({ method: "POST", requestTarget: "/repos/acme/widgets/pulls", headers: JSON_CT, body: enc("{}") }, [])).toMatchObject(deny("not-allowlisted", "outside-allowlist"));
  });

  it("a non-canonical request-target is refused before routing", () => {
    expect(classify({ requestTarget: "/repos/acme/widgets/%2e%2e/x" })).toEqual({ ...deny("invalid-action", "request-target"), class: "unknown" });
  });
});

// PR-3e (CTO E1 to E4, O4): a read outside the session's repositories goes on without a credential.
describe("classifyRequest: forward", () => {
  it("the hosts and the stripped headers are exactly these, frozen", () => {
    expect([...FORWARD_STRIPPED_HEADERS]).toEqual(["authorization", "proxy-authorization", "cookie", "x-github-otp", "idempotency-key", "x-idempotency-key"]);
    expect(Object.isFrozen(FORWARD_STRIPPED_HEADERS)).toBe(true);
  });

  /** Each with the refusal it had before, which a request with a body keeps. */
  const READS = [
    ["another repository", API_HOST, "/repos/victim/r/issues?page=2", "not-allowlisted", "outside-allowlist"],
    ["another repository's archive", ARCHIVE_HOST, "/victim/r/tar.gz/main", "not-allowlisted", "outside-allowlist"],
    ["another repository's file", GITHUB_HOST, "/victim/r/raw/main/a.txt", "not-allowlisted", "outside-allowlist"],
    ["the own repository's wiki", GITHUB_HOST, "/acme/widgets.wiki.git/info/refs?service=git-upload-pack", "not-allowlisted", "outside-allowlist"],
    ["no repository, api", API_HOST, "/search/code?q=widgets", "not-allowlisted", "no-repository"],
    ["an unreadable name", API_HOST, "/repos/acme%20x/widgets", "not-allowlisted", "no-repository"],
    ["no repository, github.com", GITHUB_HOST, "/acme", "not-allowlisted", "no-repository"],
    ["another repository's id", API_HOST, "/repositories/123456/issues?page=2", "not-allowlisted", "no-repository"],
    ["an own page", GITHUB_HOST, "/acme/widgets/blob/main/README.md", "unclassified", undefined],
    ["an own file named like a git endpoint", GITHUB_HOST, "/acme/widgets/raw/main/git-receive-pack", "unclassified", undefined],
    ["an own release file", GITHUB_HOST, "/acme/widgets/releases/download/v1/w.tgz", "unclassified", undefined],
    ["an own source archive", GITHUB_HOST, "/acme/widgets/archive/main.tar.gz", "unclassified", undefined],
    ["an own cross-repository compare", API_HOST, "/repos/acme/widgets/compare/evil:main...main", "not-allowlisted", "outside-allowlist"],
  ] as const;

  it.each(READS.flatMap(([n, ...rest]) => (["GET", "HEAD"] as const).map((m) => [`${m} ${n}`, m, ...rest] as const)))("%s", (_n, method, host, requestTarget, reason, subreason) => {
    const r = { method, host, requestTarget };
    expect(classify(r)).toEqual(FORWARD);
    expect(classify({ ...r, headers: [["Content-Encoding", "identity"]] })).toEqual(FORWARD);
    expect(classify({ ...r, headers: [["Content-Encoding", "gzip"]] })).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
    // O4: one byte of body and it is not eligible: the refusal it had before, whatever its encoding.
    expect(classify({ ...r, body: enc("x") })).toMatchObject(deny(reason, subreason));
    expect(classify({ ...r, body: enc("x"), headers: [["Content-Encoding", "gzip"]] })).toMatchObject(deny(reason, subreason));
  });

  it.each(["get", "Get", "OPTIONS", "TRACE", "QUERY", "DELETE", ""])("the method %j never forwards", (method) => {
    for (const [, host, requestTarget] of READS) expect(classify({ method, host, requestTarget }).outcome, requestTarget).toBe("deny");
  });

  // #14892: gh asks this address by itself (see GH_BACKGROUND_PATH).
  it.each(["/event-subscriptions", "/event-subscriptions?per_page=1", "/event-subscriptions/", "/%65vent-subscriptions", "/Event-Subscriptions", "/event-subscriptions%3Bx"])("%s never forwards", (requestTarget) => {
    for (const method of ["GET", "HEAD"]) expect(classify({ host: API_HOST, method, requestTarget }), method).toEqual({ ...deny("not-allowlisted", "no-repository"), class: "unknown" });
  });

  it.each([
    [API_HOST, "/event-subscriptions-x"],
    [API_HOST, "/users/x/event-subscriptions"],
    [GITHUB_HOST, "/event-subscriptions"],
  ] as const)("%s %s is another address and still forwards", (host, requestTarget) => {
    expect(classify({ host, requestTarget })).toEqual(FORWARD);
  });

  // CLO L1 condition 4: receive-pack never forwards. Only the exact fetch shapes of git's endpoints have a route.
  it.each([
    "/info/refs?service=git-receive-pack",
    "/info/refs?service=git-receive-pack&x=1",
    "/info/refs/?service=git-receive-pack",
    "/info/refs?service=git-receive-pack%00",
    "/info/refs?x=1&service=git-upload-pack",
    "/info/refs",
    "/Info/Refs?service=git-receive-pack",
    "/info/%72efs?service=git-receive-pack",
    "/git-receive-pack",
    "/git-receive-pack?service=git-upload-pack",
    "/git-upload-pack",
    "/git-upload-pack?service=git-upload-pack",
    "/git-upload-pack?service=git-receive-pack",
    "/info/lfs",
    "/info/lfs/locks",
  ])("the git or Git LFS address %j never forwards, for any repository", (tail) => {
    for (const method of ["GET", "HEAD"]) {
      expect(classify({ host: GITHUB_HOST, method, requestTarget: `/victim/r.git${tail}` })).toMatchObject(deny("not-allowlisted", "outside-allowlist"));
      // A name the policy cannot read is no way around it: escaped, with a character the policy's owner rule does not take, or starting with a dash.
      for (const name of ["ac%6de/widgets.git", "acme/wid%67ets.git", "jane_corp/app.git", "-oth/app.git"]) {
        expect(classify({ host: GITHUB_HOST, method, requestTarget: `/${name}${tail}` }), name).toEqual({ ...deny("not-allowlisted", "no-repository"), class: "unknown" });
      }
      expect(classify({ host: GITHUB_HOST, method, requestTarget: `/acme/widgets.git${tail}` }).outcome, method).not.toBe("forward");
    }
  });

  // CTO, row 6 as amended on 2026-12-26: not only right behind two segments. The reason is the one the path had: its first two
  // segments are read as a repository.
  it.each([
    ["/x.git/info/refs?service=git-receive-pack", "no-repository"],
    ["/info/refs?service=git-receive-pack", "outside-allowlist"],
    ["/info/refs", "outside-allowlist"],
    ["/git-receive-pack", "no-repository"],
    ["/git-upload-pack", "no-repository"],
    ["/x/git-receive-pack", "outside-allowlist"],
    ["/x.git/info/%72efs?service=git-receive-pack", "no-repository"],
    ["/x.git/info/lfs/locks", "no-repository"],
    ["/info/lfs/locks", "outside-allowlist"],
    ["/a/b/c.git/info/refs?service=git-receive-pack", "outside-allowlist"],
    ["/a/b/c.git/info/refs", "outside-allowlist"],
    ["/a/b/c/info/refs?service=git-receive-pack", "outside-allowlist"],
    ["/a/b/c/d.git/info/refs?service=git%2Dreceive-pack", "outside-allowlist"],
    ["/a/b/c.git/git-receive-pack", "outside-allowlist"],
    ["/a/b/c.g%69t/git-receive-pack", "outside-allowlist"],
    ["/a/b/c.git/info/lfs/locks", "outside-allowlist"],
    ["/a/b/c.git/info/lfs/a%0Ab", "outside-allowlist"],
    ["/a/b/c.git/info/lfs/a%E2%80%A8b", "outside-allowlist"],
    // Git LFS addresses that end as discovery does, with the exact query of a fetch.
    ["/x.git/info/lfs/info/refs?service=git-upload-pack", "no-repository"],
    ["/o/r.git/info/lfs/info/refs?service=git-upload-pack", "outside-allowlist"],
    ["/o/r.git/info/lfs/locks/info/refs?service=git-upload-pack", "outside-allowlist"],
    ["/a/b/c.git/info/lfs/info/%72efs/?service=git-upload-pack", "outside-allowlist"],
    // The accepted cost: a page of a file at that path. GitHub refuses it as an old git request, unless it has another query.
    ["/o/r/blob/main/info/refs", "outside-allowlist"],
    ["/o/r/blob/main/info/refs?plain=1", "outside-allowlist"],
  ])("%s never forwards, though no repository stands right before it", (requestTarget, subreason) => {
    for (const method of ["GET", "HEAD"]) expect(classify({ host: GITHUB_HOST, method, requestTarget }), method).toMatchObject(deny("not-allowlisted", subreason));
  });

  // A server can drop a trailing blank or a `;` parameter, so neither turns a git or Git LFS address into a page.
  it.each([
    "/victim/r.git/info/refs%SFX%?service=git-receive-pack",
    "/a/b/c/info/refs%SFX%?service=git-receive-pack",
    "/x/info/lfs%SFX%",
    "/x/git-receive-pack%SFX%",
    "/victim/r.git/git-upload-pack%SFX%",
  ])("%s never forwards with an escaped blank, mark or control character after the name", (address) => {
    for (const suffix of ["%20", "%09", "%0a", "%0D%0A", "%C2%A0", "%20/", "/%20", "/%3bx/", "%3b", "%3Bx", "%3bx%3by", "%20%3bx/", "%20%3bx%20y", "%3Fx=1", "%23x", "%1f"]) {
      for (const method of ["GET", "HEAD"]) {
        expect(classify({ host: GITHUB_HOST, method, requestTarget: address.replace("%SFX%", suffix) }), suffix).toMatchObject(deny("not-allowlisted"));
      }
    }
    for (const suffix of ["x", "-x", "%2Dx", "%20notes.md"]) expect(classify({ host: GITHUB_HOST, requestTarget: address.replace("%SFX%", suffix) }), suffix).toEqual(FORWARD);
  });

  it.each([
    "/victim/r.git/info%3Bx/refs?service=git-receive-pack",
    "/victim/r.git/info%20/refs?service=git-receive-pack",
    "/victim/r.git/info/%20/refs?service=git-receive-pack",
    "/victim/r.git/info%09/lfs/locks",
    "/victim/r.git/info/lfs%3bx/locks",
    "/victim/r.git/info%3Fx/refs?service=git-receive-pack",
    "/a/b/c.git%20/git-receive-pack",
    "/a/b/c%3Bx.git/git-receive-pack",
    "/a/b/c%1fx.git/info/lfs",
    "/%20/r.git/git-receive-pack",
    "/%3bx/git-upload-pack",
  ])("%s never forwards: a blank, mark or control character ends any segment", (requestTarget) => {
    for (const method of ["GET", "HEAD"]) expect(classify({ host: GITHUB_HOST, method, requestTarget }), method).toMatchObject({ outcome: "deny" });
  });

  it.each([
    "/x.git/info/refs?service=git-upload-pack",
    "/a/b/c.git/info/refs?service=git-upload-pack",
    "/o/r/blob/main/git-receive-pack",
    "/o/r/raw/main/git-receive-pack",
    "/o/r/tree/git-receive-pack",
    "/o/r/tree/main/info/lfs",
    "/o/r/blob/main/info/lfs/x",
    "/o/r/info/lfsx",
    "/o/r/blob/main/t/x.git/HEAD",
    "/o/r/blob/main/t/x.git/git-receive-pack",
    "/o/r/blob/main/docs/info/refs%20old.md",
    "/o/r/tree/main/info/refs%20old/sub",
    "/o/r/releases/download/info/refs%3B1/a.zip",
    "/acme/widgets/blob/main/info/refs%20notes.md",
  ])("%s still forwards: the exact fetch address, or a page", (requestTarget) => {
    for (const method of ["GET", "HEAD"]) expect(classify({ host: GITHUB_HOST, method, requestTarget }), method).toEqual(FORWARD);
  });

  it.each(["GET", "HEAD", "POST"])("%s of GraphQL is refused in every spelling", (method) => {
    for (const requestTarget of ["/graphql", "/GraphQL/?query=x", "/%67raphql", "/graph%51L?query=x"]) expect(classify({ method, requestTarget }), requestTarget).toEqual({ ...deny("graphql-refused", "graphql-form"), class: "graphql" });
  });

  it("an own-repository path on codeload with no rule stays unclassified, and nothing on uploads forwards", () => {
    expect(classify({ host: ARCHIVE_HOST, requestTarget: "/acme/widgets" })).toMatchObject(deny("unclassified"));
    for (const requestTarget of ["/", "/repos/victim/r/releases/1/assets", "/repos/acme/widgets/releases/1/assets"]) {
      expect(classify({ host: UPLOADS_HOST, requestTarget }).outcome, requestTarget).toBe("deny");
    }
  });

  const UP_CT: [string, string] = ["Content-Type", "application/x-git-upload-pack-request"];
  const clone = (headers: Headers, body: Uint8Array) => classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/victim/r.git/git-upload-pack", headers, body });

  it("another repository's upload-pack POST forwards, a gzip one with its decoded bytes", () => {
    expect(clone([UP_CT], enc("0009done\n"))).toEqual(FORWARD);
    expect(clone([UP_CT, ["Content-Encoding", "gzip"]], new Uint8Array(gzipSync(Buffer.from("0009done\n"))))).toEqual({ ...FORWARD, decoded: enc("0009done\n") });
  });

  it("... after the checks an own repository's gets: content type, encoding, gzip, cap", () => {
    const gz = (b: Buffer) => new Uint8Array(gzipSync(b));
    expect(clone([], enc("0009done\n"))).toEqual({ ...deny("invalid-action", "content-type"), class: "read" });
    expect(clone([UP_CT, ["Content-Encoding", "br"]], enc("0009done\n"))).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
    expect(clone([UP_CT, ["Content-Encoding", "gzip"]], enc("0009done\n"))).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
    expect(clone([UP_CT, ["Content-Encoding", "gzip"]], gz(Buffer.alloc(VEND_BODY_CAP_BYTES + 1, 0x41)))).toEqual({ ...deny("body-too-large"), class: "read" });
  });
});

// CTO, review of PR #14745: a forward refuses a body, so a read that gets the token does too.
describe("classifyRequest: a read with the credential has no body", () => {
  it.each([
    ["by name", API_HOST, "/repos/acme/widgets/issues", "read"],
    ["by id", API_HOST, `/repositories/${OWN_ID}/issues`, "read"],
    ["an archive", ARCHIVE_HOST, "/acme/widgets/tar.gz/main", "read"],
    ["fetch discovery", GITHUB_HOST, "/acme/widgets.git/info/refs?service=git-upload-pack", "read"],
    ["push discovery", GITHUB_HOST, "/acme/widgets.git/info/refs?service=git-receive-pack", "push-discovery"],
  ] as const)("%s", (_n, host, requestTarget, cls) => {
    for (const method of ["GET", "HEAD"]) {
      const r = { method, host, requestTarget };
      if (method === "GET") expect(classify(r)).toMatchObject({ outcome: "inject", class: cls });
      const withBody = classify({ ...r, body: enc("_method=x") });
      expect(withBody.outcome, method).toBe("deny");
      if (method === "GET") expect(withBody).toEqual({ ...deny("unclassified"), class: cls });
      if (method === "GET") expect(classify({ ...r, body: enc("x"), headers: [["Content-Encoding", "gzip"]] })).toEqual({ ...deny("invalid-action", "encoding"), class: cls });
    }
  });
});

// PR-3e (CTO E8, N7): page 2 of every list names the repository by id.
describe("classifyRequest: /repositories/<id>", () => {
  it.each(["GET", "HEAD"])("%s on an own id is an inject read; any other id forwards", (method) => {
    for (const tail of ["", "/issues?page=2", "/compare/main...feature"]) {
      expect(classify({ method, requestTarget: `/repositories/${OWN_ID}${tail}` }), tail).toEqual({ outcome: "inject", class: "read" });
      expect(classify({ method, requestTarget: `/repositories/7${tail}` }, ALLOWED, [OWN_ID, 7]), tail).toEqual({ outcome: "inject", class: "read" });
      expect(classify({ method, requestTarget: `/repositories/42421${tail}` }), tail).toEqual(FORWARD);
    }
  });

  it.each(["GET", "HEAD"])("%s on an own id is identity only, like a read by name", (method) => {
    for (const encodings of [["gzip"], ["br"], ["gzip", "identity"]]) {
      const headers: Headers = encodings.map((v): [string, string] => ["Content-Encoding", v]);
      expect(classify({ method, requestTarget: `/repositories/${OWN_ID}/issues`, headers }), encodings.join()).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
    }
    expect(classify({ method, requestTarget: `/repositories/${OWN_ID}/issues`, headers: [["Content-Encoding", "identity"]] })).toEqual({ outcome: "inject", class: "read" });
  });

  it("the largest id is compared exactly", () => {
    const max = Number.MAX_SAFE_INTEGER;
    expect(classify({ requestTarget: `/repositories/${max}` }, ALLOWED, [max])).toEqual({ outcome: "inject", class: "read" });
    expect(classify({ requestTarget: `/repositories/${max - 1}` }, ALLOWED, [max])).toEqual(FORWARD);
    // Past the safe range two ids share one number: compared as text, never as numbers.
    expect(classify({ requestTarget: "/repositories/9007199254740993" }, ALLOWED, [max + 1])).toEqual(FORWARD);
  });

  it.each([`0${OWN_ID}`, `+${OWN_ID}`, `${OWN_ID}.0`, "4.242e3", "0x1092", `%34242`, `${OWN_ID}%20`, `${OWN_ID}abc`])("%s is not the own id: no token", (id) => {
    expect(classify({ requestTarget: `/repositories/${id}/issues` })).toEqual(FORWARD);
  });

  it.each(["Repositories", "REPOSITORIES", "%72epositories"])("/%s/<own id> is not the route: no token", (word) => {
    expect(classify({ requestTarget: `/${word}/${OWN_ID}/issues` })).toEqual(FORWARD);
  });

  it("an own id's cross-repository compare forwards", () => {
    for (const t of ["compare/main...evil:main", "COMPARE/evil%3Amain...main"]) expect(classify({ requestTarget: `/repositories/${OWN_ID}/${t}` }), t).toEqual(FORWARD);
  });

  it.each(["POST", "PUT", "PATCH", "DELETE", "get"])("%s on the own id is no-repository", (method) => {
    expect(classify({ method, requestTarget: `/repositories/${OWN_ID}/pulls`, headers: JSON_CT, body: enc("{}") })).toEqual({ ...deny("not-allowlisted", "no-repository"), class: "unknown" });
  });

  it("the id route is the API host's alone", () => {
    expect(classify({ host: GITHUB_HOST, requestTarget: `/repositories/${OWN_ID}/issues` })).toEqual(FORWARD);
    expect(classify({ host: UPLOADS_HOST, requestTarget: `/repositories/${OWN_ID}/issues` })).toMatchObject(deny("not-allowlisted", "no-repository"));
  });
});

describe("classifyRequest: reads (rows 1, 24, 37, 43)", () => {
  it.each([
    [API_HOST, "GET", "/repos/acme/widgets"],
    [API_HOST, "HEAD", "/repos/acme/widgets/pulls/3"],
    [API_HOST, "GET", "/repos/acme/widgets/issues?state=open"],
    [ARCHIVE_HOST, "GET", "/acme/widgets/tar.gz/refs/heads/main"],
    [ARCHIVE_HOST, "HEAD", "/acme/widgets/zip/main"],
    [GITHUB_HOST, "GET", "/acme/widgets.git/info/refs?service=git-upload-pack"],
    [GITHUB_HOST, "GET", "/acme/widgets/info/refs?service=git-upload-pack"],
  ] as const)("%s %s %s is an inject read", (host, method, requestTarget) => {
    expect(classify({ host, method, requestTarget })).toEqual({ outcome: "inject", class: "read", repository: "acme/widgets" });
  });

  const UP_CT: [string, string] = ["Content-Type", "application/x-git-upload-pack-request"];
  it.each([
    [[UP_CT] as Headers, enc("0032want " + SHA("c") + "\n00000009done\n")],
    [[UP_CT, ["Content-Encoding", "gzip"]] as Headers, new Uint8Array(gzipSync(Buffer.from("0009done\n")))],
    [[UP_CT, ["Content-Encoding", "identity"]] as Headers, enc("0009done\n")],
  ])("the upload-pack POST is an inject read (%#)", (headers, body) => {
    const gzip = headers.some(([, v]) => v === "gzip");
    // A gzip body comes back decoded, once, for the interceptor's stand-in check (CTO R6).
    expect(classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-upload-pack", headers, body })).toEqual({
      outcome: "inject",
      class: "read",
      repository: "acme/widgets",
      ...(gzip ? { decoded: enc("0009done\n") } : {}),
    });
  });

  // F104 (as amended by CTO R6): the upload-pack POST decodes gzip with the git-push decoder and limit, once, and returns the
  // decoded bytes for the interceptor's stand-in check after the gate; GET/HEAD reads are identity only.
  const uploadPost = (headers: Headers, body: Uint8Array) =>
    classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-upload-pack", headers: [UP_CT, ...headers], body });

  // Escalated review of #13848 (structural map row 6): git's own request type, exactly once; a form body never reaches a
  // credential on the one POST route that is not a REST write.
  it.each([
    ["no Content-Type", [] as Headers],
    ["a form Content-Type", [["Content-Type", "application/x-www-form-urlencoded"]] as Headers],
    ["two Content-Types", [UP_CT, UP_CT] as Headers],
    ["a receive-pack Content-Type", [["Content-Type", "application/x-git-receive-pack-request"]] as Headers],
  ])("the upload-pack POST with %s is content-type", (_n, headers) => {
    expect(
      classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-upload-pack", headers, body: enc("0009done\n") }),
    ).toEqual({ ...deny("invalid-action", "content-type"), class: "read" });
  });

  it("the upload-pack POST gzip body decoding past the cap is body-too-large; exactly the cap is a read (F104)", () => {
    const over = Buffer.alloc(VEND_BODY_CAP_BYTES + 1, 0x41);
    expect(uploadPost([["Content-Encoding", "gzip"]], new Uint8Array(gzipSync(over)))).toEqual({ ...deny("body-too-large"), class: "read" });
    const atCap = uploadPost([["Content-Encoding", "gzip"]], new Uint8Array(gzipSync(over.subarray(0, VEND_BODY_CAP_BYTES))));
    expect(atCap).toMatchObject({ outcome: "inject", class: "read", repository: "acme/widgets" });
    // The decoded bytes, compared as bytes (a deep compare of 3 MiB is too slow).
    const decoded = atCap.outcome === "inject" && atCap.class === "read" ? atCap.decoded : undefined;
    expect(decoded !== undefined && Buffer.from(decoded).equals(over.subarray(0, VEND_BODY_CAP_BYTES))).toBe(true);
  });

  it.each([
    ["not gzip", () => Buffer.from("0009done\n")],
    ["truncated", () => gzipSync(Buffer.from("0009done\n")).subarray(0, 20)],
    ["trailing bytes", () => Buffer.concat([gzipSync(Buffer.from("0009done\n")), Buffer.from("junk")])],
    ["multi-member", () => Buffer.concat([gzipSync(Buffer.from("0009")), gzipSync(Buffer.from("done\n"))])],
  ])("the upload-pack POST with a gzip body that is %s is encoding (F104)", (_n, make) => {
    expect(uploadPost([["Content-Encoding", "gzip"]], new Uint8Array(make()))).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
  });

  it.each([
    [API_HOST, "GET", "/repos/acme/widgets"],
    [API_HOST, "HEAD", "/repos/acme/widgets/pulls/3"],
    [ARCHIVE_HOST, "GET", "/acme/widgets/tar.gz/refs/heads/main"],
    [GITHUB_HOST, "GET", "/acme/widgets.git/info/refs?service=git-upload-pack"],
  ] as const)("a GET/HEAD read on %s %s %s is identity only (F104)", (host, method, requestTarget) => {
    for (const ce of ["gzip", "br", "deflate", "x-gzip", "GZIP", "gzip, identity"]) {
      expect(classify({ host, method, requestTarget, headers: [["Content-Encoding", ce]] }), ce).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
    }
    expect(classify({ host, method, requestTarget, headers: [["Content-Encoding", "gzip"], ["Content-Encoding", "gzip"]] })).toEqual({
      ...deny("invalid-action", "encoding"),
      class: "read",
    });
    expect(classify({ host, method, requestTarget, headers: [["Content-Encoding", "identity"]] })).toEqual({ outcome: "inject", class: "read", repository: "acme/widgets" });
  });

  it("the upload-pack POST with another encoding is encoding", () => {
    expect(
      classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-upload-pack", headers: [["Content-Encoding", "br"]], body: enc("x") }),
    ).toEqual({ ...deny("invalid-action", "encoding"), class: "read" });
  });

  it.each(["get", "Get", "OPTIONS", "PROPFIND", "TRACE", "Post", "head"])("method %j on an allowlisted path is no read: unclassified", (method) => {
    expect(classify({ method })).toMatchObject(deny("unclassified"));
    expect(classify({ host: GITHUB_HOST, method, requestTarget: "/acme/widgets.git/info/refs?service=git-upload-pack" })).toMatchObject(deny("unclassified"));
  });

  it("an allowlisted inject-host path with no template is unclassified", () => {
    expect(classify({ host: UPLOADS_HOST, method: "POST", requestTarget: "/repos/acme/widgets/releases/1/assets", body: enc("x") })).toMatchObject(deny("unclassified"));
    expect(classify({ host: UPLOADS_HOST, requestTarget: "/repos/acme/widgets/releases/1/assets" })).toMatchObject(deny("unclassified"));
    expect(classify({ host: ARCHIVE_HOST, requestTarget: "/acme/widgets" })).toMatchObject(deny("unclassified"));
  });
});

describe("classifyRequest: REST writes (AC-B14, rows 2, 18, 37)", () => {
  const BODY = enc('{"title":"t","head":"feat","base":"main"}');
  const COMMENT = enc('{"body":"hello"}');
  const write = (over: Partial<ClassifyInput> = {}) => classify({ method: "POST", requestTarget: "/repos/acme/widgets/pulls", headers: JSON_CT, body: BODY, ...over });

  it("an allowlisted endpoint with one application/json is a rest write with its canonical fields", () => {
    expect(write()).toEqual({
      outcome: "write",
      class: "rest",
      repository: "acme/widgets",
      bodyBytes: BODY.length,
      fields: {
        method: "POST",
        repository: "acme/widgets",
        path: "/repos/acme/widgets/pulls",
        query: "",
        body_sha256: createHash("sha256").update(BODY).digest("hex"),
        body: '{"title":"t","head":"feat","base":"main"}',
      },
    });
    expect(write({ requestTarget: "/repos/acme/widgets/issues/42/comments", body: COMMENT })).toMatchObject({ class: "rest", fields: { path: "/repos/acme/widgets/issues/42/comments" } });
  });

  it.each([
    ["application/json; charset=utf-8"],
    ["Application/JSON"],
    ["application/json;charset=\"utf-8\""],
    ["application/json \t; \tCharset=UTF-8"],
  ])("Content-Type %j is accepted", (ct) => {
    expect(write({ headers: [["Content-Type", ct]] })).toMatchObject({ outcome: "write", class: "rest" });
  });

  it.each([
    ["none", []],
    ["two", [["Content-Type", "application/json"], ["content-type", "application/json"]]],
    ["two by underscore", [["Content-Type", "application/json"], ["Content_Type", "application/json"]]],
    ["form", [["Content-Type", "application/x-www-form-urlencoded"]]],
    ["text", [["Content-Type", "text/plain"]]],
    ["vendor json", [["Content-Type", "application/vnd.github+json"]]],
    ["json with another charset", [["Content-Type", "application/json; charset=latin1"]]],
    ["json suffix", [["Content-Type", "application/jsonx"]]],
    // #13872 (CTO T27): exactly the header and the value the card's content was read under; nothing another reader could fold.
    ["one underscore spelling", [["Content_Type", "application/json"]]],
    ["a name with a trailing space", [["Content-Type ", "application/json"]]],
    ["an unbalanced charset quote", [["Content-Type", 'application/json; charset="utf-8']]],
    ["a vertical tab before the parameter", [["Content-Type", "application/json\u000b;charset=utf-8"]]],
    ["a no-break space at the end", [["Content-Type", "application/json\u00a0"]]],
    ["a second parameter", [["Content-Type", "application/json; charset=utf-8; boundary=x"]]],
  ] as Array<[string, Headers]>)("Content-Type %s is content-type", (_n, headers) => {
    expect(write({ headers })).toEqual({ ...deny("invalid-action", "content-type"), class: "rest" });
  });

  // #13872: only a body the Owner's card can show whole is a write.
  const padded = (bytes: number) => enc(`{"body":"${"a".repeat(bytes - 11)}"}`);
  const commentWrite = (body: Uint8Array) => write({ requestTarget: "/repos/acme/widgets/issues/42/comments", body });

  it("a body of exactly 64 KiB is a write that carries its exact text; one byte more is body-over-card-cap, unparsed", () => {
    const at = padded(65_536);
    expect(at.length).toBe(65_536);
    const out = commentWrite(at);
    expect(out).toMatchObject({ outcome: "write", class: "rest", bodyBytes: 65_536 });
    expect(out.outcome === "write" && out.class === "rest" ? out.fields.body : null).toBe(new TextDecoder().decode(at));
    const parse = vi.spyOn(JSON, "parse");
    try {
      expect(commentWrite(padded(65_537))).toEqual({ ...deny("body-too-large", "body-over-card-cap"), class: "rest" });
      expect(parse).not.toHaveBeenCalled();
    } finally {
      parse.mockRestore();
    }
  });

  it("the cap counts bytes, not characters", () => {
    const body = new TextEncoder().encode(`{"body":"${"é".repeat(32_763)}"}`);
    expect(body.length).toBe(65_537);
    expect(commentWrite(body)).toEqual({ ...deny("body-too-large", "body-over-card-cap"), class: "rest" });
  });

  it.each([
    ["an empty body", enc("")],
    ["not JSON", enc("title=t")],
    ["an array", enc("[]")],
    ["a bad UTF-8 byte inside a string", new Uint8Array([...enc('{"body":"a'), 0xff, ...enc('"}')])],
    ["a byte order mark", new Uint8Array([0xef, 0xbb, 0xbf, ...enc('{"body":"a"}')])],
    ["a member sent twice", enc('{"body":"a","body":"b"}')],
    ["an unknown member", enc('{"body":"a","labels":["x"]}')],
    ["a pull request body on a comment", BODY],
  ])("%s is body-not-showable", (_n, body) => {
    expect(commentWrite(body)).toEqual({ ...deny("invalid-action", "body-not-showable"), class: "rest" });
  });

  it("a comment body on a pull request is body-not-showable", () => {
    expect(write({ body: COMMENT })).toEqual({ ...deny("invalid-action", "body-not-showable"), class: "rest" });
  });

  it.each([["gzip"], ["identity, gzip"], ["br"], ["x-gzip"]])("Content-Encoding %j on a REST write is encoding", (ce) => {
    expect(write({ headers: [...JSON_CT, ["Content-Encoding", ce]] })).toEqual({ ...deny("invalid-action", "encoding"), class: "rest" });
  });

  it("an explicit identity encoding is identity", () => {
    expect(write({ headers: [...JSON_CT, ["Content-Encoding", "identity"]] })).toMatchObject({ outcome: "write", class: "rest" });
  });

  it.each([
    ["DELETE", "/repos/acme/widgets/issues/1/comments"],
    ["PATCH", "/repos/acme/widgets/pulls"],
    ["PUT", "/repos/acme/widgets/pulls/1/merge"],
    ["POST", "/repos/acme/widgets/pulls?draft=true"],
    ["POST", "/repos/acme/widgets/issues/0/comments"],
    ["POST", "/repos/Acme/Widgets/Pulls"],
    ["Post", "/repos/acme/widgets/pulls"],
  ])("%s %s is unclassified", (method, requestTarget) => {
    expect(write({ method, requestTarget })).toMatchObject(deny("unclassified"));
  });

  // Review of #13848 (quality P2-b, CTO R5): the owner and repo segments are matched and hashed lowercased; the repository field
  // and the empty query are unchanged. (The forwarded request-target is the carrier's, never rewritten: conformance row 48a.)
  it("a mixed-case owner/repo write is a write whose hashed path lowercases only those two segments", () => {
    const out = write({ requestTarget: "/repos/Acme/Widgets/issues/7/comments", body: COMMENT });
    expect(out).toMatchObject({ outcome: "write", class: "rest", repository: "acme/widgets" });
    expect(out.outcome === "write" && out.class === "rest" ? out.fields : null).toMatchObject({ path: "/repos/acme/widgets/issues/7/comments", query: "", repository: "acme/widgets" });
  });
});

describe("classifyRequest: push discovery (AC-L7, rows 8, 9, 45)", () => {
  const advert = (requestTarget: string, over: Partial<ClassifyInput> = {}) => classify({ host: GITHUB_HOST, requestTarget, ...over });
  const post = (body: Uint8Array, over: Partial<ClassifyInput> = {}) =>
    classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack", body, ...over });

  it("the receive-pack ref advertisement GET is push-discovery", () => {
    for (const t of ["/acme/widgets.git/info/refs?service=git-receive-pack", "/acme/widgets/info/refs?service=git-receive-pack"]) {
      expect(advert(t)).toEqual({ outcome: "inject", class: "push-discovery", repository: "acme/widgets" });
    }
  });

  it("the receive-pack POST whose whole body is 0000 is push-discovery", () => {
    expect(post(enc("0000"))).toEqual({ outcome: "inject", class: "push-discovery", repository: "acme/widgets" });
  });

  it("a body of 0000 that says it is gzip is not discovery", () => {
    expect(post(enc("0000"), { headers: [["Content-Encoding", "gzip"]] })).toMatchObject(deny("invalid-action", "encoding"));
  });

  it("the advertisement with a body is not discovery", () => {
    expect(advert("/acme/widgets.git/info/refs?service=git-receive-pack", { body: enc("x") })).toMatchObject(deny("unclassified"));
  });

  it("the advertisement with a non-identity encoding is encoding", () => {
    expect(advert("/acme/widgets.git/info/refs?service=git-receive-pack", { headers: [["Content-Encoding", "gzip"]] })).toEqual({
      ...deny("invalid-action", "encoding"),
      class: "push-discovery",
    });
  });

  it.each([
    "/acme/widgets/info/refs?service=git-receive-pack&service=git-receive-pack",
    "/acme/widgets/info/refs?service=git-receive-pack&x=1",
    "/acme/widgets/info/refs?x=1&service=git-receive-pack",
    "/acme/widgets/info/refs/?service=git-receive-pack",
    "/acme/widgets/git-upload-pack?service=git-receive-pack",
    "/acme/widgets/info/refs?service=git-receive-pack%00",
  ])("the negative shape %j is never push-discovery", (t) => {
    const r = advert(t);
    expect(r.outcome).toBe("deny");
    expect(r).not.toMatchObject({ class: "push-discovery", outcome: "inject" });
  });

  it("a query on the receive-pack POST is never push-discovery", () => {
    expect(classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack?x=1", body: enc("0000") })).toMatchObject(deny("unclassified"));
  });

  it("a gzipped 0000 is never push-discovery and never a write: no ref update is invalid-action", () => {
    // It parsed (no update, no capability list), so the refusal carries it for the git reply (CTO R1).
    const out = post(new Uint8Array(gzipSync(Buffer.from("0000"))), { headers: [["Content-Encoding", "gzip"]] });
    // obs N2: a receive-pack body that is no push the parser could read, or carries no update, is `receive-pack`.
    expect(out).toMatchObject({ ...deny("invalid-action", "receive-pack"), class: "git-push", push: { updates: [], capabilities: [] } });
  });

  it("0000 plus one byte has no parsed update: invalid-action", () => {
    expect(post(enc("0000\n"))).toEqual({ ...deny("invalid-action", "receive-pack"), class: "git-push" });
  });

  it("an empty receive-pack body is invalid-action", () => {
    expect(post(EMPTY)).toEqual({ ...deny("invalid-action", "receive-pack"), class: "git-push" });
  });
});

describe("classifyRequest: the Git LFS download batch (PR-3e; CTO E9, O3; CLO L4)", () => {
  const OID = "ab".repeat(32);
  const LFS_CT: Headers = [["Content-Type", "application/vnd.git-lfs+json"]];
  const TARGET = "/acme/widgets.git/info/lfs/objects/batch";
  // The members the real client (3.6.1) sends, in its order.
  const BODY = { operation: "download", objects: [{ oid: OID, size: 12 }], transfers: ["lfs-standalone-file", "basic", "ssh"], ref: { name: "refs/heads/main" }, hash_algo: "sha256" };
  const raw = (body: string | Uint8Array, over: Partial<ClassifyInput> = {}) =>
    classify({ host: GITHUB_HOST, method: "POST", requestTarget: TARGET, headers: LFS_CT, body: typeof body === "string" ? new Uint8Array(Buffer.from(body, "utf8")) : body, ...over });
  const batch = (over: Record<string, unknown> = {}) => raw(JSON.stringify({ ...BODY, ...over }));
  const INJECT = { outcome: "inject", class: "read", repository: "acme/widgets" };
  const REFUSED = { ...deny("unclassified"), class: "unknown" };

  it("a download batch for an own repository is an injected read, with or without `.git`, in any case", () => {
    expect(batch()).toEqual(INJECT);
    for (const requestTarget of ["/acme/widgets/info/lfs/objects/batch", "/Acme/Widgets.git/info/lfs/objects/batch"]) expect(raw(JSON.stringify(BODY), { requestTarget }), requestTarget).toEqual(INJECT);
    expect(raw(`{"operation":"download","objects":[{"oid":"${OID}","size":0}]}`)).toEqual(INJECT);
    expect(batch({ ref: null })).toEqual(INJECT);
    expect(batch({ objects: Array.from({ length: 1000 }, () => ({ oid: OID, size: 1 })) })).toEqual(INJECT);
  });

  it.each([
    ["an upload", { operation: "upload" }],
    ["another operation", { operation: "verify" }],
    ["a capitalised value", { operation: "Download" }],
    ["an operation that is a list", { operation: ["download"] }],
    ["no objects", { objects: [] }],
    ["1001 objects", { objects: Array.from({ length: 1001 }, () => ({ oid: OID, size: 1 })) }],
    ["objects that are no list", { objects: { oid: OID, size: 1 } }],
    ["a missing size", { objects: [{ oid: OID }] }],
    ["a negative size", { objects: [{ oid: OID, size: -1 }] }],
    ["a fractional size", { objects: [{ oid: OID, size: 1.5 }] }],
    ["a size as text", { objects: [{ oid: OID, size: "1" }] }],
    ["an uppercase oid", { objects: [{ oid: OID.toUpperCase(), size: 1 }] }],
    ["a short oid", { objects: [{ oid: OID.slice(1), size: 1 }] }],
    ["an oid with a line end", { objects: [{ oid: `${OID.slice(1)}\n`, size: 1 }] }],
    ["another member in an object", { objects: [{ oid: OID, size: 1, actions: {} }] }],
    ["one good object and one bad one", { objects: [{ oid: OID, size: 1 }, null] }],
    ["another top-level member", { extra: 1 }],
    ["a capitalised second operation", { Operation: "upload" }],
    ["an override member", { _method: "PUT" }],
    ["a ref as text", { ref: "refs/heads/main" }],
    ["a ref with another member", { ref: { name: "refs/heads/main", x: 1 } }],
    ["a ref whose name is no text", { ref: { name: 1 } }],
  ])("%s is unclassified", (_n, over) => {
    expect(batch(over)).toEqual(REFUSED);
  });

  it.each([
    ["a second operation", `{"operation":"upload","operation":"download","objects":[{"oid":"${OID}","size":1}]}`],
    ["an escaped second operation", `{"\\u006fperation":"upload","operation":"download","objects":[{"oid":"${OID}","size":1}]}`],
    ["no operation", `{"objects":[{"oid":"${OID}","size":1}]}`],
    ["a list", "[]"],
    ["null", "null"],
    ["an empty body", ""],
    ["no JSON", "operation=download"],
    ["a byte-order mark", `\ufeff${JSON.stringify(BODY)}`],
  ])("%s is unclassified", (_n, body) => {
    expect(raw(body)).toEqual(REFUSED);
  });

  it("bytes that are no UTF-8 are unclassified", () => {
    const text = JSON.stringify({ ...BODY, ref: { name: "refs/heads/m~in" } });
    expect(raw(text)).toEqual(INJECT);
    expect(raw(new Uint8Array(Buffer.from(text, "utf8").map((b) => (b === 0x7e ? 0xff : b))))).toEqual(REFUSED);
  });

  // O3: five escapes the client's JSON writer puts in a branch name, and no other backslash: a quote is legal and stays refused.
  it.each(["\\u0026", "\\u003c", "\\u003e", "\\u2028", "\\u2029"])("the escape %s in a branch name passes", (escape) => {
    expect(raw(JSON.stringify(BODY).replace("heads/main", `heads/a${escape}b`))).toEqual(INJECT);
  });
  it.each(["\\\\u0026", "\\u003C", "\\u006f", "\\n", '\\"', "\\/"])("the escape %s is unclassified", (escape) => {
    expect(raw(JSON.stringify(BODY).replace("heads/main", `heads/a${escape}b`))).toEqual(REFUSED);
  });

  it("the content type is exactly one LFS type, with at most a UTF-8 charset", () => {
    for (const v of ["application/vnd.git-lfs+json; charset=utf-8", "application/vnd.git-lfs+json;charset=UTF-8"]) expect(raw(JSON.stringify(BODY), { headers: [["content-type", v]] }), v).toEqual(INJECT);
    const wrong: Headers[] = [[], JSON_CT, [["Content-Type", "application/vnd.git-lfs+json; charset=latin1"]], [["Content-Type", "application/vnd.git-lfs+jsonx"]], [...LFS_CT, ...LFS_CT]];
    for (const headers of wrong) expect(raw(JSON.stringify(BODY), { headers }), JSON.stringify(headers)).toEqual({ ...deny("invalid-action", "content-type"), class: "unknown" });
  });

  it("the encoding is identity", () => {
    for (const encoding of ["gzip", "br"]) expect(raw(JSON.stringify(BODY), { headers: [...LFS_CT, ["Content-Encoding", encoding]] }), encoding).toEqual({ ...deny("invalid-action", "encoding"), class: "unknown" });
  });

  it("another repository's batch, a query, another method, an upload path and a lock change never inject", () => {
    const body = JSON.stringify(BODY);
    expect(raw(body, { requestTarget: "/victim/r.git/info/lfs/objects/batch" })).toEqual({ ...deny("not-allowlisted", "outside-allowlist"), class: "unknown" });
    for (const requestTarget of [`${TARGET}?`, `${TARGET}?x=1`, `${TARGET}/`, "/acme/widgets.git/info/lfs/locks", "/acme/widgets.git/info/lfs/locks/verify", "/acme/widgets.git/info/lfs/locks/1/unlock"]) expect(raw(body, { requestTarget }), requestTarget).toEqual(REFUSED);
    for (const method of ["PUT", "post"]) expect(raw(body, { method }), method).toEqual(REFUSED);
    expect(raw(body, { host: API_HOST }).outcome).toBe("deny");
  });

  // A forward has no credential, so GitHub answers 401 and git-lfs asks again without end (CTO, 2026-12-26).
  it.each(["GET", "HEAD"])("a %s on the Git LFS API never forwards", (method) => {
    for (const tail of ["info/lfs/locks", "info/lfs/locks?limit=1", "info/lfs/locks?service=git-upload-pack", "info/lfs/locks/verify", "in%66o/lfs/locks", "INFO/lfs/locks", "info/lfs/objects/batch"]) {
      for (const own of ["acme/widgets.git", "Acme/widgets"]) expect(classify({ host: GITHUB_HOST, method, requestTarget: `/${own}/${tail}` }), tail).toEqual(REFUSED);
      expect(classify({ host: GITHUB_HOST, method, requestTarget: `/victim/r.git/${tail}` }), tail).toEqual({ ...deny("not-allowlisted", "outside-allowlist"), class: "unknown" });
    }
    // An encoded slash is refused earlier, by the request-target check.
    expect(classify({ host: GITHUB_HOST, method, requestTarget: "/victim/r.git/info%2Flfs/locks" }).outcome).toBe("deny");
  });

  it("a page that only has `info/lfs` in its path still forwards", () => {
    for (const requestTarget of ["/acme/widgets/blob/main/info/lfs/x", "/other/repo/tree/main/info/lfs", "/acme/widgets/info/lfsx"]) expect(classify({ host: GITHUB_HOST, requestTarget }), requestTarget).toEqual(FORWARD);
  });
});

describe("classifyRequest: git push (rows 9, 20, 22, 44)", () => {
  const post = (body: Uint8Array, headers: Headers = []) =>
    classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack", headers, body });

  it("a well-formed one-update push is a git-push write with the parsed command section and the pack", () => {
    const r = post(enc(pushBody()));
    expect(r).toEqual({
      outcome: "write",
      class: "git-push",
      repository: "acme/widgets",
      push: {
        updates: [{ ref: "refs/heads/feat-0", old: SHA("a"), new: SHA("b") }],
        capabilities: ["report-status", "side-band-64k"],
        pushOptions: [],
        shallow: [],
        objectFormat: "sha1",
        pack: enc(PACK),
      },
    });
  });

  it("an identical gzip body decodes to the same push", () => {
    const plain = post(enc(pushBody()));
    const gz = post(new Uint8Array(gzipSync(Buffer.from(pushBody(), "latin1"))), [["Content-Encoding", "gzip"]]);
    // The same push; the gzip one also returns its decoded bytes (CTO R6).
    expect(gz).toEqual({ ...plain, decoded: enc(pushBody()) });
  });

  // Every push option is refused (#14893): an option can skip a check or start something on the server.
  it.each(["ci.skip", "x=y", "fast_forward=yes", "FAST-FORWARD", "merge_request.create", "note with space"])("a push carrying the push option %j is refused", (opt) => {
    const out = post(enc(pushBody({ caps: "report-status push-options", options: [opt] })));
    // A push that parsed carries itself on the refusal, for the git reply's ref lines (CTO R1). An option with a space fails the
    // parser (push options are printable ASCII with no space), so that one carries none and is `receive-pack` (obs N2).
    const parses = !opt.includes(" ");
    expect(out).toMatchObject({ ...deny("invalid-action", parses ? "push-option" : "receive-pack"), class: "git-push" });
    expect(out.outcome === "deny" ? out.push?.pushOptions : null).toEqual(parses ? [opt] : undefined);
  });

  it("push options negotiated with none sent are a write", () => {
    expect(post(enc(pushBody({ caps: "report-status push-options", options: [] })))).toMatchObject({ outcome: "write", push: { pushOptions: [] } });
  });

  it.each([
    ["x-gzip"],
    ["GZIP"],
    ["Gzip"],
    ["gzip, identity"],
    ["gzip,gzip"],
    [" gzip"],
    ["deflate"],
    ["br"],
    ["compress"],
  ])("Content-Encoding %j is encoding", (ce) => {
    expect(post(new Uint8Array(gzipSync(Buffer.from(pushBody(), "latin1"))), [["Content-Encoding", ce]])).toEqual({ ...deny("invalid-action", "encoding"), class: "git-push" });
  });

  it("two Content-Encoding headers are encoding", () => {
    const body = new Uint8Array(gzipSync(Buffer.from(pushBody(), "latin1")));
    expect(post(body, [["Content-Encoding", "gzip"], ["Content-Encoding", "gzip"]])).toEqual({ ...deny("invalid-action", "encoding"), class: "git-push" });
    expect(post(body, [["Content-Encoding", "gzip"], ["Content_Encoding", "identity"]])).toEqual({ ...deny("invalid-action", "encoding"), class: "git-push" });
  });

  it.each([
    ["multi-member", () => Buffer.concat([gzipSync(Buffer.from(pushBody().slice(0, 20), "latin1")), gzipSync(Buffer.from(pushBody().slice(20), "latin1"))])],
    ["empty first member", () => Buffer.concat([gzipSync(Buffer.alloc(0)), gzipSync(Buffer.from(pushBody(), "latin1"))])],
    ["trailing bytes", () => Buffer.concat([gzipSync(Buffer.from(pushBody(), "latin1")), Buffer.from("junk")])],
    ["a duplicated trailer", () => {
      const g = gzipSync(Buffer.from(pushBody(), "latin1"));
      return Buffer.concat([g, g.subarray(g.length - 8)]);
    }],
    ["truncated", () => gzipSync(Buffer.from(pushBody(), "latin1")).subarray(0, 30)],
    ["bad crc", () => {
      const g = Buffer.from(gzipSync(Buffer.from(pushBody(), "latin1")));
      g[g.length - 8] ^= 0xff;
      return g;
    }],
    ["bad isize", () => {
      const g = Buffer.from(gzipSync(Buffer.from(pushBody(), "latin1")));
      g[g.length - 1] ^= 0x01;
      return g;
    }],
    ["not gzip", () => Buffer.from(pushBody(), "latin1")],
    ["raw deflate", () => deflateRawSync(Buffer.from(pushBody(), "latin1"))],
  ])("a gzip body that is %s is encoding", (_n, make) => {
    expect(post(new Uint8Array(make()), [["Content-Encoding", "gzip"]])).toEqual({ ...deny("invalid-action", "encoding"), class: "git-push" });
  });

  it("a gzip body decoding past the cap is body-too-large (row 20); exactly the cap is not", () => {
    // A synthesized body: one update and a pack header, then filler to the length wanted (receive-pack.ts checks the header only).
    const head = pushBody().slice(0, -PACK.length) + PACK.slice(0, 12);
    const over = Buffer.concat([Buffer.from(head, "latin1"), Buffer.alloc(VEND_BODY_CAP_BYTES + 1 - head.length, 0x41)]);
    const at = over.subarray(0, VEND_BODY_CAP_BYTES);
    expect(post(new Uint8Array(gzipSync(over)), [["Content-Encoding", "gzip"]])).toEqual({ ...deny("body-too-large"), class: "git-push" });
    expect(post(new Uint8Array(gzipSync(at)), [["Content-Encoding", "gzip"]])).toMatchObject({ outcome: "write", class: "git-push" });
  });

  // A first command line of exactly 0xaa bytes, so its length has hex letters: 4 + 94 + NUL + 70 caps + LF.
  const HEX_LETTER_PUSH = pkt(`${SHA("a")} ${SHA("b")} refs/heads/x\0report-status agent=${"x".repeat(50)}\n`) + "0000" + PACK;

  it("control: the lowercase 0xaa length parses", () => {
    expect(HEX_LETTER_PUSH.startsWith("00aa")).toBe(true);
    expect(post(enc(HEX_LETTER_PUSH))).toMatchObject({ outcome: "write", class: "git-push" });
  });

  it.each([
    ["a push-cert section", () => pkt(`push-cert\0report-status\n`) + pkt("certificate version 0.1\n") + "0000" + PACK],
    ["uppercase pkt-line hex", () => HEX_LETTER_PUSH.replace(/^00aa/, "00AA")],
    ["malformed pkt-line hex", () => "zzzz" + pushBody().slice(4)],
    ["a length past the end", () => "ffff" + pushBody().slice(4)],
    ["a length under 4", () => "0003" + pushBody().slice(4)],
    ["the delimiter packet", () => "0001" + pushBody().slice(4)],
    ["an empty line", () => "0004" + pushBody().slice(4)],
    ["a bad command", () => pkt(`${SHA("a")} refs/heads/x\0report-status\n`) + "0000"],
    ["mixed oid lengths", () => pkt(`${SHA("a")} ${"b".repeat(64)} refs/heads/x\0report-status\n`) + "0000"],
    ["an uppercase oid", () => pkt(`${SHA("A")} ${SHA("b")} refs/heads/x\0report-status\n`) + "0000"],
    ["a ref outside refs/", () => pkt(`${SHA("a")} ${SHA("b")} HEAD\0report-status\n`) + "0000"],
    ["no flush after the commands", () => pkt(`${SHA("a")} ${SHA("b")} refs/heads/x\0report-status\n`)],
    ["push options unterminated", () => pkt(`${SHA("a")} ${SHA("b")} refs/heads/x\0push-options\n`) + "0000" + pkt("opt\n")],
  ])("a receive-pack body with %s is invalid-action", (_n, make) => {
    expect(post(enc(make()))).toEqual({ ...deny("invalid-action", "receive-pack"), class: "git-push" });
  });
});

// #14893, Guard 4: no broker push updates the default branch, `main`, `master` or a ref outside `refs/heads/`, deletes a ref, or
// updates more than one. Every push passes this arm before an approval is read, so the refusal holds with a card approved.
describe("classifyRequest: the refs a push may never write (#14893, Guard 4)", () => {
  type Update = readonly [ref: string, neu?: string, old?: string];
  const ZERO = "0".repeat(40);
  const body = (updates: readonly Update[], option = false) => {
    const lines = updates.map(([ref, neu, old], i) => {
      const line = `${old ?? SHA("a")} ${neu ?? SHA("b")} ${ref}`;
      return pkt(i === 0 ? `${line}\0report-status${option ? " push-options" : ""}\n` : `${line}\n`);
    });
    return enc(`${lines.join("")}0000${option ? `${pkt("ci.skip\n")}0000` : ""}${updates.some(([, neu]) => neu !== ZERO) ? PACK : ""}`);
  };
  const push = (updates: readonly Update[], defaultBranch: string | null = TRUNK, option = false) =>
    classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack", body: body(updates, option) }, ALLOWED, [OWN_ID], defaultBranch);
  const refusedAs = (subreason: string, refs: readonly string[]) => ({ ...deny("invalid-action", subreason), class: "git-push", push: { updates: refs.map((ref) => ({ ref })) } });

  it.each([
    ["the default branch", "refs/heads/trunk", TRUNK],
    ["a default branch with a slash", "refs/heads/release/next", "release/next"],
    ["main, when it is not the default branch", "refs/heads/main", TRUNK],
    ["master, when it is not the default branch", "refs/heads/master", TRUNK],
    ["main, when it is", "refs/heads/main", "main"],
  ])("%s is default-branch", (_n, ref, defaultBranch) => {
    expect(push([[ref]], defaultBranch)).toMatchObject(refusedAs("default-branch", [ref]));
  });

  // Row 2 and row 7: git compares ref names byte for byte, so only the exact name is the default branch.
  it.each(["main-menu", "main/menu", "Main", "MASTER", "trunk-2", "trunk/x", "Trunk", "x/trunk", "x/main", "runk", "feature"])("a branch named %s is a write", (name) => {
    expect(push([[`refs/heads/${name}`]])).toMatchObject({ outcome: "write", class: "git-push" });
  });

  it("a branch that differs from the default branch only by letter case is a write, either way", () => {
    expect(push([["refs/heads/release"]], "Release")).toMatchObject({ outcome: "write" });
    expect(push([["refs/heads/Release"]], "Release")).toMatchObject(refusedAs("default-branch", ["refs/heads/Release"]));
  });

  it.each(["refs/tags/v1", "refs/tags/main", "refs/pull/1/head", "refs/notes/commits", "refs/headsx/feature", "refs/Heads/feature", "refs/heads", "refs/remotes/origin/feature"])(
    "%s is ref-outside-heads",
    (ref) => {
      expect(push([[ref]])).toMatchObject(refusedAs("ref-outside-heads", [ref]));
    },
  );

  it.each(["refs/heads/feature", "refs/heads/trunk", "refs/tags/v1"])("a delete of %s is delete", (ref) => {
    expect(push([[ref, ZERO]])).toMatchObject(refusedAs("delete", [ref]));
  });

  // The session's code picks the encoding, so a gzip body gets the same refusals.
  it.each<[string, readonly Update[], string | null, boolean]>([
    ["default-branch", [["refs/heads/trunk"]], TRUNK, false],
    ["default-branch", [["refs/heads/main"]], TRUNK, false],
    ["ref-outside-heads", [["refs/tags/v1"]], TRUNK, false],
    ["delete", [["refs/heads/feature", ZERO]], TRUNK, false],
    ["too-many-updates", [["refs/heads/a"], ["refs/heads/b"]], TRUNK, false],
    ["push-option", [["refs/heads/feature"]], TRUNK, true],
    ["default-branch-unknown", [["refs/heads/feature"]], null, false],
  ])("a gzip push is %s too (%j)", (subreason, updates, defaultBranch, option) => {
    const r = classify(
      { host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack", headers: [["Content-Encoding", "gzip"]], body: new Uint8Array(gzipSync(body(updates, option))) },
      ALLOWED,
      [OWN_ID],
      defaultBranch,
    );
    expect(r).toMatchObject(refusedAs(subreason, updates.map(([ref]) => ref)));
  });

  // An all-zero old id creates the ref: a new `main` or tag is refused like an update of one.
  it.each([
    ["refs/heads/main", "default-branch"],
    ["refs/heads/trunk", "default-branch"],
    ["refs/tags/v1", "ref-outside-heads"],
  ])("a push that creates %s is %s", (ref, subreason) => {
    expect(push([[ref, SHA("b"), ZERO]])).toMatchObject(refusedAs(subreason, [ref]));
  });

  it("a delete with sha256 ids is delete", () => {
    const line = `${"a".repeat(64)} ${"0".repeat(64)} refs/heads/feature\0report-status object-format=sha256\n`;
    const r = classify({ host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack", body: enc(`${pkt(line)}0000`) }, ALLOWED, [OWN_ID], TRUNK);
    expect(r).toMatchObject(refusedAs("delete", ["refs/heads/feature"]));
  });

  // Stock git refuses these spellings; without the parser's check each would pass the byte comparison and get a card.
  it.each(["refs/heads//main", "refs/heads/./main", "refs/heads/main/", "refs/heads/x/../main", "refs/heads/main.lock", "refs/heads/a.lock/b", "refs/heads/main.", "refs/heads/a..b", "refs/heads/a@{b", ...[..."~^:?*[\\"].map((c) => `refs/heads/a${c}b`)])(
    "%s is no ref name, so the body is refused",
    (ref) => {
      expect(push([[ref]])).toEqual({ ...deny("invalid-action", "receive-pack"), class: "git-push" });
    },
  );

  it.each(["a@b", "a{b", "a.b", "a.locks", "feat/#1-x"])("a branch named %s is a valid ref name and a write", (name) => {
    expect(push([[`refs/heads/${name}`]])).toMatchObject({ outcome: "write", class: "git-push" });
  });

  // Row 1: a second update is refused whatever it names, so no check can look at the first one alone.
  it.each([
    ["two feature branches", ["refs/heads/a", "refs/heads/b"]],
    ["a feature branch, then the default branch", ["refs/heads/a", "refs/heads/trunk"]],
    ["a feature branch, then a tag", ["refs/heads/a", "refs/tags/v1"]],
    ["the same branch twice", ["refs/heads/a", "refs/heads/a"]],
  ])("%s is too-many-updates", (_n, refs) => {
    expect(push(refs.map((r) => [r] as const))).toMatchObject(refusedAs("too-many-updates", refs));
  });

  it("101 updates are too-many-updates too, with every one parsed", () => {
    const refs = Array.from({ length: 101 }, (_, i) => `refs/heads/b${i}`);
    expect(push(refs.map((r) => [r] as const))).toMatchObject(refusedAs("too-many-updates", refs));
  });

  // Row 3: with the default branch unknown, any push could be to it.
  it.each([["refs/heads/feature"], ["refs/heads/main"], ["refs/tags/v1"]])("a push of %s with the default branch unknown is default-branch-unknown", (ref) => {
    expect(push([[ref]], null)).toMatchObject(refusedAs("default-branch-unknown", [ref]));
    expect(push([[ref]], "")).toMatchObject(refusedAs("default-branch-unknown", [ref]));
  });

  // A push that breaks two rules gets the first reason `pushRefusal` checks. An unknown default branch comes first, because it is
  // the only one that emails.
  it.each<[string, readonly Update[], string | null, string, boolean]>([
    ["unknown, two refs", [["refs/heads/a"], ["refs/heads/b"]], null, "default-branch-unknown", false],
    ["unknown, a delete", [["refs/heads/a", ZERO]], null, "default-branch-unknown", false],
    ["unknown, an option", [["refs/heads/a"]], null, "default-branch-unknown", true],
    ["two refs, an option", [["refs/heads/a"], ["refs/heads/b"]], TRUNK, "too-many-updates", true],
    ["the default branch, an option", [["refs/heads/trunk"]], TRUNK, "default-branch", true],
    ["a tag, an option", [["refs/tags/v1"]], TRUNK, "ref-outside-heads", true],
  ])("%s, so the first reason wins", (_n, updates, defaultBranch, subreason, option) => {
    expect(push(updates, defaultBranch, option)).toMatchObject(refusedAs(subreason, updates.map(([ref]) => ref)));
  });

  it("with the default branch unknown, reads, push discovery and REST writes are unchanged", () => {
    const with_ = (over: Partial<ClassifyInput>, d: string | null) => classify(over, ALLOWED, [OWN_ID], d);
    const requests: Partial<ClassifyInput>[] = [
      { host: GITHUB_HOST, requestTarget: "/acme/widgets.git/info/refs?service=git-receive-pack" },
      { host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets.git/git-receive-pack", body: enc("0000") },
      { requestTarget: "/repos/acme/widgets/issues" },
      { method: "POST", requestTarget: "/repos/acme/widgets/issues/7/comments", headers: JSON_CT, body: enc('{"body":"hello"}') },
    ];
    for (const r of requests) {
      expect(with_(r, null), r.requestTarget).toEqual(with_(r, TRUNK));
      expect(with_(r, null).outcome, r.requestTarget).not.toBe("deny");
    }
  });
});

describe("decodeGzipMember", () => {
  it("decodes one member with a header name and extra field", () => {
    const plain = Buffer.from("hello push");
    const g = Buffer.from(gzipSync(plain));
    // FNAME: rebuild the header with flag 0x08 and a zero-terminated name.
    const named = Buffer.concat([g.subarray(0, 3), Buffer.from([0x08]), g.subarray(4, 10), Buffer.from("n\0"), g.subarray(10)]);
    expect(decodeGzipMember(new Uint8Array(named), 1024)).toEqual({ ok: true, bytes: new Uint8Array(plain) });
  });

  it("refuses reserved flag bits", () => {
    const g = Buffer.from(gzipSync(Buffer.from("x")));
    g[3] = 0x20;
    expect(decodeGzipMember(new Uint8Array(g), 1024)).toEqual({ ok: false, tooLarge: false });
  });

  it("reports a decode past the limit as too large", () => {
    expect(decodeGzipMember(new Uint8Array(gzipSync(Buffer.alloc(11))), 10)).toEqual({ ok: false, tooLarge: true });
    expect(decodeGzipMember(new Uint8Array(gzipSync(Buffer.alloc(10))), 10)).toMatchObject({ ok: true });
  });
});

describe("every refusal reason is a VEND_REASONS member", () => {
  it("over a sweep of shapes", () => {
    const shapes: Array<Partial<ClassifyInput>> = [
      { method: "POST", requestTarget: "/graphql" },
      { requestTarget: "/user" },
      { method: "DELETE" },
      { method: "POST", requestTarget: "/repos/acme/widgets/pulls" },
      { host: GITHUB_HOST, method: "POST", requestTarget: "/acme/widgets/git-receive-pack", body: enc("0000x") },
      { requestTarget: "/repos/acme/../x" },
    ];
    for (const s of shapes) {
      const r = classify(s);
      if (r.outcome === "deny") expect(VEND_REASONS).toContain(r.reason);
    }
  });
});
