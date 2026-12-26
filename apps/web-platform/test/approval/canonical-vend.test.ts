/**
 * #11637 PR-1 (CLO B-5): the credential broker's vend canonical action. `canonicalizeVendAction(kind, host, fields)` is the
 * only vend builder: a two-member discriminated union (`git-push`, `rest`) of strict schemas, the request host passed as
 * its own argument (the only source of `fields.host`) and checked against the one inject-host tuple. It throws only
 * `ApprovalCanonicalError` (never a ZodError that could echo a path or a query). The tool-call entry points
 * (`canonicalizeAction`, `handlerArgsKey`) refuse the vend name, and `computeActionHash` hashes a vend action only when
 * it has exactly the shape this builder returns.
 *
 * Synthesized data only (reserved example names, UUID-shaped ids).
 */
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  ApprovalCanonicalError,
  canonicalJson,
  canonicalizeAction,
  canonicalizeVendAction,
  handlerArgsKey,
  isVendRestEndpoint,
  VEND_REST_ENDPOINTS,
  type VendCanonicalAction,
} from "@/server/approval/canonical";
import { computeActionHash } from "@/server/approval/hash-key";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { CONVERSATION_ID, SHA40, TOOLS, WORKSPACE_ID } from "./fixtures";
import { COMMENT_BODY_TEXT, restVend } from "../helpers/vend-rest-fixture";

const ZERO40 = "0".repeat(40);
const SHA40_B = "b82d4f3b82d4f3b82d4f3b82d4f3b82d4f3b82d4";

const gitPush = () => ({
  repository: "example-org/example-repo",
  updates: [{ ref: "refs/heads/feature-x", old: ZERO40, new: SHA40 }],
  capabilities: ["report-status", "side-band-64k"],
  push_options: [] as string[],
});
const rest = () => restVend({ endpoint: "pull-request" }).fields;
/** The `rest` fields for a path, with the body its endpoint takes, so only the path can be what refuses (#13872). */
const restAt = (path: string, repository = "example-org/example-repo") => ({
  ...restVend({ endpoint: path.includes("comments") ? "issue-comment" : "pull-request", repository }).fields,
  path,
});
const P = "/repos/example-org/example-repo";

const hashOf = (action: VendCanonicalAction) =>
  computeActionHash({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action });

/** Asserts the call throws an ApprovalCanonicalError with the given code (and never another error class). */
function expectCode(fn: () => unknown, code: string) {
  let thrown: unknown;
  try {
    fn();
  } catch (err) {
    thrown = err;
  }
  expect(thrown, "expected a throw").toBeInstanceOf(ApprovalCanonicalError);
  expect((thrown as ApprovalCanonicalError).code).toBe(code);
  return thrown as ApprovalCanonicalError;
}

afterEach(() => {
  vi.unstubAllEnvs();
});

describe("canonicalizeVendAction: the two vend kinds", () => {
  it("git-push builds { v: 1, tool: the vend name, fields } with the host and kind from their own arguments", () => {
    const a = canonicalizeVendAction("git-push", "github.com", gitPush());
    expect(a.v).toBe(1);
    expect(a.tool).toBe(CREDENTIAL_VEND_TOOL);
    expect(a.fields).toEqual({ kind: "git-push", host: "github.com", ...gitPush() });
  });

  it("rest builds the action with method, host, repository, path, query, body_sha256 and the exact body text (#13872)", () => {
    const a = canonicalizeVendAction("rest", "api.github.com", rest());
    expect(a.fields).toEqual({ kind: "rest", host: "api.github.com", ...rest() });
    expect(a.fields.body).toBe(restVend({ endpoint: "pull-request" }).bytes.toString("utf8"));
  });

  it.each([
    ["github.com", true, false],
    ["api.github.com", false, true],
    ["uploads.github.com", false, false],
    ["codeload.github.com", false, false],
  ])("%s: git-push %s, rest %s (each kind only on the hosts it writes to)", (host, push, restOk) => {
    for (const [kind, fields, ok] of [["git-push", gitPush(), push], ["rest", rest(), restOk]] as const) {
      if (ok) expect(canonicalizeVendAction(kind, host, fields).fields.host).toBe(host);
      else expectCode(() => canonicalizeVendAction(kind, host, fields), "invalid_input");
    }
  });

  it("the largest accepted sizes are accepted", () => {
    const u = { ref: `refs/${"r".repeat(250)}`, old: ZERO40, new: SHA40 };
    const f = { ...gitPush(), updates: Array(100).fill(u), capabilities: Array.from({ length: 64 }, (_, i) => `c${String(i).padStart(2, "0")}`.padEnd(256, "c")), push_options: Array(16).fill("p".repeat(256)) };
    expect(canonicalizeVendAction("git-push", "github.com", f).fields.updates).toHaveLength(100);
    const repository = `${"o".repeat(39)}/${"r".repeat(100)}`;
    const path = `/repos/${repository}/issues/9999999999/comments`;
    expect(canonicalizeVendAction("rest", "api.github.com", restAt(path, repository)).fields.path).toBe(path);
  });

  it("an all-zero old or new sha (create / delete) and a 64-hex sha are accepted", () => {
    const f = {
      ...gitPush(),
      updates: [
        { ref: "refs/heads/a", old: ZERO40, new: SHA40 },
        { ref: "refs/heads/b", old: SHA40, new: ZERO40 },
        { ref: "refs/heads/c", old: "c".repeat(64), new: "d".repeat(64), fast_forward: "yes" },
      ],
    };
    expect(canonicalizeVendAction("git-push", "github.com", f).fields.updates).toHaveLength(3);
  });

  it("the stored object is plain canonical JSON (key order of the input does not change it)", () => {
    const shuffled = { push_options: [], capabilities: ["report-status", "side-band-64k"], updates: gitPush().updates, repository: "example-org/example-repo" };
    expect(canonicalJson(canonicalizeVendAction("git-push", "github.com", shuffled))).toBe(
      canonicalJson(canonicalizeVendAction("git-push", "github.com", gitPush())),
    );
  });

  it("VEND_REST_ENDPOINTS is exactly the two POST templates (CTO F52; PR-3b AC-B17 compares the policy to it)", () => {
    expect(VEND_REST_ENDPOINTS).toEqual([
      { method: "POST", path: "/repos/{repo}/pulls" },
      { method: "POST", path: "/repos/{repo}/issues/{n}/comments" },
    ]);
  });
});

describe("canonicalizeVendAction: every field mutation flips the hash", () => {
  const base = hashOf(canonicalizeVendAction("git-push", "github.com", gitPush()));
  const restBase = hashOf(canonicalizeVendAction("rest", "api.github.com", rest()));

  const gitMutations: Array<[string, () => VendCanonicalAction]> = [
    ["repository", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), repository: "example-org/other-repo" })],
    ["updates[0].ref", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], ref: "refs/heads/main" }] })],
    ["updates[0].old", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], old: SHA40_B, fast_forward: "yes" }] })],
    ["updates[0].new", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], new: SHA40_B }] })],
    ["a second update", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [...gitPush().updates, { ref: "refs/tags/v1", old: ZERO40, new: SHA40_B }] })],
    ["capabilities", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), capabilities: ["report-status"] })],
    ["push_options", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), push_options: ["ci.skip"] })],
  ];
  it.each(gitMutations)("git-push: %s", (_name, build) => {
    expect(hashOf(build())).not.toBe(base);
  });

  // method, host and query each have one accepted value (CTO F52), so they have no mutation. `body` and `body_sha256` change
  // together or the action is refused (#13872). A comment's path needs a comment's body, so it is compared with its own base.
  const commentBase = hashOf(canonicalizeVendAction("rest", "api.github.com", restAt(`${P}/issues/1/comments`)));
  const restMutations: Array<[string, () => VendCanonicalAction]> = [
    ["repository", () => canonicalizeVendAction("rest", "api.github.com", restVend({ endpoint: "pull-request", repository: "example-org/other-repo" }).fields)],
    ["path", () => canonicalizeVendAction("rest", "api.github.com", restAt(`${P}/issues/1/comments`))],
    ["path: the issue number", () => canonicalizeVendAction("rest", "api.github.com", restAt(`${P}/issues/2/comments`))],
    ["body and body_sha256", () => canonicalizeVendAction("rest", "api.github.com", restVend({ endpoint: "pull-request", bodyText: rest().body.replace("Fix", "fix") }).fields)],
  ];
  it.each(restMutations)("rest: %s", (_name, build) => {
    expect(hashOf(build())).not.toBe(restBase);
    if (_name === "path: the issue number") expect(hashOf(build())).not.toBe(commentBase);
  });

  it("the same action hashes the same (determinism control, so the flips above are not noise)", () => {
    expect(hashOf(canonicalizeVendAction("git-push", "github.com", gitPush()))).toBe(base);
    expect(hashOf(canonicalizeVendAction("rest", "api.github.com", rest()))).toBe(restBase);
  });
});

describe("canonicalizeVendAction: refusals (ApprovalCanonicalError only)", () => {
  it("an extra key at the top level, or inside an update, throws", () => {
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), force: true }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), headers: "x" }), "invalid_input");
    expectCode(
      () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], force: true }] }),
      "invalid_input",
    );
  });

  it("a host inside the fields throws (the request host argument is the only source of fields.host), even when it agrees", () => {
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), host: "github.com" }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), host: "uploads.github.com" }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), kind: "rest" }), "invalid_input");
  });

  it("a host outside the inject-host tuple throws (exact match: no case-folding, no trailing dot, no suffix)", () => {
    for (const host of ["gist.github.com", "GitHub.com", "github.com.", "github.com.example.com", "example.com", "", " github.com"]) {
      expectCode(() => canonicalizeVendAction("git-push", host, gitPush()), "invalid_server_derived");
      expectCode(() => canonicalizeVendAction("rest", host, rest()), "invalid_server_derived");
    }
  });

  it("a GET (or any method outside the write set) throws", () => {
    for (const method of ["GET", "HEAD", "OPTIONS", "post", ""]) {
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), method }), "invalid_input");
    }
  });

  // CTO F52: POST is the only method, on both endpoints.
  it.each(["PUT", "PATCH", "DELETE"])("rest: the method %s throws", (method) => {
    for (const path of [`${P}/pulls`, `${P}/issues/1/comments`]) {
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...restAt(path), method }), "invalid_input");
    }
  });

  it("rest: the uploads host throws (api.github.com only, CTO F52)", () => {
    expectCode(() => canonicalizeVendAction("rest", "uploads.github.com", rest()), "invalid_input");
  });

  it("the graphql kind, a read kind and an unknown kind throw unsupported_tool (no schema exists for them)", () => {
    for (const kind of ["graphql", "read", "unknown", "", "GIT-PUSH", "__proto__"]) {
      expectCode(() => canonicalizeVendAction(kind, "api.github.com", rest()), "unsupported_tool");
    }
  });

  it("a body field is required on rest and throws on git-push (#13872)", () => {
    const { body: _b, ...noBody } = rest();
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", noBody), "invalid_input");
    for (const body of [undefined, null, 7, { title: "x" }]) expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body }), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), body: "pack" }), "invalid_input");
  });

  // #13872: each row breaks exactly one rule. The sha256 always matches the text except in the first two, so nothing else refuses.
  describe("rest: the shown body is the bound body", () => {
    const comment = (bodyText: string) => () => canonicalizeVendAction("rest", "api.github.com", restVend({ bodyText }).fields);

    it("a valid body under another body's fingerprint throws", () => {
      const other = restVend({ endpoint: "pull-request", bodyText: '{"title":"Other","head":"feat/login","base":"main"}' }).fields;
      expect(canonicalizeVendAction("rest", "api.github.com", other).fields.body).toBe(other.body);
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body: other.body }), "invalid_input");
    });
    it("one changed character throws", () => {
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body: rest().body.replace("login form", "Login form") }), "invalid_input");
    });
    it.each([
      ["a member the card has no row for", '{"body":"a","labels":"x"}'],
      ["a member sent twice", '{"body":"shown","body":"sent"}'],
      ["a member sent twice under an escaped spelling", '{"body":"shown","\\u0062ody":"sent"}'],
      ["a U+0000 escape", '{"body":"a\\u0000b"}'],
      ["an unpaired surrogate escape", '{"body":"a\\ud800b"}'],
      ["text that is not JSON", "hello"],
      ["a missing required member", "{}"],
    ])("%s throws, although its fingerprint is right", (_n, bodyText) => {
      expectCode(comment(bodyText), "invalid_input");
    });
    it("a comment body on the pull request endpoint throws", () => {
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), ...pick(restVend({ bodyText: COMMENT_BODY_TEXT }).fields) }), "invalid_input");
    });
    it("the cap is 65,536 bytes, not characters; over it nothing is parsed", () => {
      const at = `{"body":"${"a".repeat(65_525)}"}`;
      expect(comment(at)().fields.body).toBe(at);
      const over = `{"body":"${"\u00e9".repeat(32_763)}"}`;
      expect(over.length).toBeLessThan(65_536);
      expect(Buffer.byteLength(over)).toBe(65_537);
      const parse = vi.spyOn(JSON, "parse");
      try {
        expectCode(comment(over), "invalid_input");
        expect(parse).not.toHaveBeenCalled();
      } finally {
        parse.mockRestore();
      }
    });
    it("the same members with other white space are another action (T29)", () => {
      const a = comment('{"body":"a"}')();
      const b = comment('{"body": "a"}')();
      vi.stubEnv("SENTRY_USERID_PEPPER", "synthesized-pepper-not-a-secret");
      expect(hashOf(a)).not.toBe(hashOf(b));
    });
    const pick = ({ body, body_sha256 }: { body: string; body_sha256: string }) => ({ body, body_sha256 });
  });

  it("missing fields, an empty update list, a bad sha, a bad body_sha256 and a non-object throw", () => {
    const { repository: _r, ...noRepo } = gitPush();
    expectCode(() => canonicalizeVendAction("git-push", "github.com", noRepo), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [] }), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ref: "refs/heads/x", old: "abc", new: SHA40 }] }), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ref: "refs/heads/x", old: ZERO40, new: SHA40.toUpperCase() }] }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body_sha256: rest().body_sha256.toUpperCase() }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body_sha256: rest().body_sha256.slice(2) }), "invalid_input");
    for (const bad of [null, undefined, "x", 1, [gitPush()]]) {
      expectCode(() => canonicalizeVendAction("git-push", "github.com", bad), "invalid_input");
    }
  });

  // CTO F52: the path is one VEND_REST_ENDPOINTS template, instantiated with the action's own repository, exactly.
  it.each([
    ["another repository", "/repos/evil/other/pulls"],
    ["a repository that starts the same", "/repos/example-org/example-repo-evil/pulls"],
    ["the pulls of a sibling repository", "/repos/example-org/other-repo/pulls"],
    ["the bare repository", P],
    ["the bare repository with a slash", `${P}/`],
    ["graphql", "/graphql"],
    ["another case", "/repos/Example-Org/example-repo/pulls"],
    ["the issues collection", `${P}/issues`],
    ["an issue", `${P}/issues/1`],
    ["the comments of no issue", `${P}/issues/comments`],
    ["issue 0", `${P}/issues/0/comments`],
    ["an issue number with a leading zero", `${P}/issues/01/comments`],
    ["an 11-digit issue number", `${P}/issues/12345678901/comments`],
    ["a negative issue number", `${P}/issues/-1/comments`],
    ["an issue number that is not a number", `${P}/issues/one/comments`],
    ["a pull merge", `${P}/pulls/1/merge`],
    ["a pull review", `${P}/pulls/1/reviews`],
    ["a pull's review comments", `${P}/pulls/1/comments`],
    ["a contents write", `${P}/contents/a.txt`],
    ["a git ref write", `${P}/git/refs`],
    ["a trailing slash", `${P}/pulls/`],
    ["a trailing slash after comments", `${P}/issues/1/comments/`],
    ["a trailing newline", `${P}/pulls\n`],
    ["a matrix parameter", `${P}/pulls;x=1`],
    ["an encoded question mark", `${P}/pulls%3Fx=1`],
    ["an encoded hash", `${P}/pulls%23x`],
    ["an encoded semicolon", `${P}/pulls%3Bx`],
    ["an encoded letter", `${P}/pull%73`],
    ["an encoded slash in the repository", "/repos/example-org%2Fexample-repo/pulls"],
    ["a dot-dot segment", `${P}/../other/pulls`],
    ["a dot segment", `${P}/./pulls`],
    ["an empty segment", `${P}//pulls`],
    ["uppercase", `${P}/PULLS`],
    ["a control byte", `${P}/pulls\r\nx: y`],
    ["a query in the path", `${P}/pulls?x=1`],
    ["a fragment in the path", `${P}/pulls#x`],
    ["no leading slash", "repos/example-org/example-repo/pulls"],
    ["a doubled leading slash", `/${P}/pulls`],
    ["an absolute URL", `https://api.github.com${P}/pulls`],
    ["empty", ""],
  ])("rest: a path that is %s throws", (_n, path) => {
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", restAt(path)), "invalid_input");
    // Asked directly too: past a widened matcher the body rule could still refuse, and hide it.
    expect(isVendRestEndpoint("POST", path, "example-org/example-repo")).toBe(false);
  });

  it("rest: a path that is a dotted repository with the dot swapped throws (the repository is matched literally)", () => {
    const dotted = restVend({ endpoint: "pull-request", repository: "example-org/web.app" }).fields;
    expect(canonicalizeVendAction("rest", "api.github.com", dotted).fields.path).toBe("/repos/example-org/web.app/pulls");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...dotted, path: "/repos/example-org/webxapp/pulls" }), "invalid_input");
  });

  it.each([`${P}/pulls`, `${P}/issues/1/comments`, `${P}/issues/42/comments`, `${P}/issues/9999999999/comments`])("rest: must-pass endpoint %s", (path) => {
    expect(canonicalizeVendAction("rest", "api.github.com", restAt(path)).fields.path).toBe(path);
  });

  it.each(["Example-Org/example-repo", "example-org", "example-org/", "/example-repo", "example-org/..", "example-org/.", "example-org/a/b", "-org/repo", "example-org/a b", `example-org/${"r".repeat(101)}`])(
    "a repository %j throws in both kinds",
    (repository) => {
      expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), repository }), "invalid_input");
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), repository, path: `/repos/${repository}/pulls` }), "invalid_input");
    },
  );

  it.each([
    ["a ref outside refs/", "git-push", { updates: [{ ref: "heads/x", old: ZERO40, new: SHA40 }] }],
    ["a ref with a space", "git-push", { updates: [{ ref: "refs/heads/a b", old: ZERO40, new: SHA40 }] }],
    ["a ref with an invisible character", "git-push", { updates: [{ ref: "refs/heads/a\u202eb", old: ZERO40, new: SHA40 }] }],
    ["a ref over 255", "git-push", { updates: [{ ref: `refs/${"r".repeat(251)}`, old: ZERO40, new: SHA40 }] }],
    ["101 updates", "git-push", { updates: Array(101).fill({ ref: "refs/heads/x", old: ZERO40, new: SHA40 }) }],
    ["65 capabilities", "git-push", { capabilities: Array.from({ length: 65 }, (_, i) => `c${i}`) }],
    ["a duplicated capability", "git-push", { capabilities: ["report-status", "report-status"] }],
    ["a capability over 256", "git-push", { capabilities: ["c".repeat(257)] }],
    ["a capability with a control byte", "git-push", { capabilities: ["a\nb"] }],
    ["17 push options", "git-push", { push_options: Array(17).fill("p") }],
    ["a push option over 256", "git-push", { push_options: ["p".repeat(257)] }],
  ])("%s throws", (_n, kind, over) => {
    const [host, base] = kind === "rest" ? ["api.github.com", rest()] : ["github.com", gitPush()];
    expectCode(() => canonicalizeVendAction(kind, host, { ...base, ...over }), "invalid_input");
  });

  // CTO F52: no endpoint takes a query, so the query is the literal "" (the method-override forms included, CTO F53).
  it.each(["a=1", "per_page=1", "_method=DELETE", "a=1;_method=DELETE", "%5Fmethod=DELETE", "_method[]=DELETE", "?", "#", "&", "=", " ", "q".repeat(2049)])(
    "rest: the non-empty query %j throws",
    (query) => {
      expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), query }), "invalid_input");
    },
  );

  it("rest: a missing query throws (the empty query is bound, never implied)", () => {
    const { query: _q, ...noQuery } = rest();
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", noQuery), "invalid_input");
  });

  it("the thrown message is static: it never echoes a path, a query or a field value", () => {
    const canary = "Zq7canaryPathValue";
    const err = expectCode(
      () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), path: `/${canary}`, query: `q=${canary}`, method: "GET" }),
      "invalid_input",
    );
    expect(err.message).toBe("approval canonicalization failed: invalid_input");
    expect(JSON.stringify({ m: err.message, s: err.stack, c: (err as { cause?: unknown }).cause })).not.toContain(canary);
  });
});

describe("the tool-call entry points refuse the vend name", () => {
  it("canonicalizeAction(vend) throws unsupported_tool, whatever the input", () => {
    expectCode(() => canonicalizeAction(CREDENTIAL_VEND_TOOL, { kind: "git-push", host: "github.com", ...gitPush() }, {}), "unsupported_tool");
    expectCode(() => canonicalizeAction(CREDENTIAL_VEND_TOOL, {}, undefined), "unsupported_tool");
  });

  it("handlerArgsKey(vend) throws unsupported_tool", () => {
    expectCode(() => handlerArgsKey(CREDENTIAL_VEND_TOOL, gitPush()), "unsupported_tool");
  });

  it("must-pass: a tool-call name still canonicalizes through the same entry points", () => {
    expect(canonicalizeAction(TOOLS.kbShareCreate, { documentPath: "knowledge-base/a.md" }).tool).toBe(TOOLS.kbShareCreate);
    expect(handlerArgsKey(TOOLS.kbShareCreate, { documentPath: "knowledge-base/a.md" })).toBe('{"documentPath":"knowledge-base/a.md"}');
  });
});

describe("computeActionHash over a vend action", () => {
  it("a vend action whose fields carry no vend kind (shaped like a tool-call action) throws bad_hash_input", () => {
    const shaped = { v: 1, tool: CREDENTIAL_VEND_TOOL, fields: { documentPath: "knowledge-base/a.md" } } as unknown as VendCanonicalAction;
    expectCode(() => hashOf(shaped), "bad_hash_input");
    for (const kind of ["graphql", "read", 1, null]) {
      const k = { v: 1, tool: CREDENTIAL_VEND_TOOL, fields: { ...rest(), host: "api.github.com", kind } } as unknown as VendCanonicalAction;
      expectCode(() => hashOf(k), "bad_hash_input");
    }
  });

  it("an action the builder would refuse is not hashable (Q2), whatever its kind says", () => {
    const good = canonicalizeVendAction("rest", "api.github.com", rest());
    const push = canonicalizeVendAction("git-push", "github.com", gitPush());
    const inheritedRef = (ref: string) => ({ ...push, fields: { ...push.fields, updates: [Object.create({ ...gitPush().updates[0], ref })] } });
    for (const bad of [
      { ...good, fields: { ...good.fields, body: "raw" } },
      { ...good, fields: { ...good.fields, host: "evil.test" } },
      { ...good, fields: { ...good.fields, path: "/repos/evil/other/pulls" } },
      { ...good, v: 2 },
      { ...good, extra: 1 },
      // zod reads inherited properties; the hashed text does not. Two such actions would share one hash.
      { ...good, fields: Object.create(good.fields) },
      inheritedRef("refs/heads/a"),
      inheritedRef("refs/heads/b"),
    ]) {
      expectCode(() => hashOf(bad as unknown as VendCanonicalAction), "bad_hash_input");
    }
    expect(hashOf(good)).toMatch(/^[0-9a-f]{64}$/);
  });

  it("an action whose v or tool is inherited, not its own, is not hashable (the hashed text would lack it)", () => {
    const good = canonicalizeVendAction("git-push", "github.com", gitPush());
    const inheritedV = Object.assign(Object.create({ v: good.v }), { tool: good.tool, fields: good.fields });
    const inheritedTool = Object.assign(Object.create({ tool: good.tool }), { v: good.v, fields: good.fields });
    for (const bad of [inheritedV, inheritedTool]) expectCode(() => hashOf(bad as VendCanonicalAction), "bad_hash_input");
    expect(hashOf({ ...good })).toBe(hashOf(good)); // control: an own-property copy hashes as the original
  });

  it("two actions whose text differs at equal length hash differently", () => {
    const push = (ref: string) => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ref, old: ZERO40, new: SHA40 }] });
    const comment = (path: string) => canonicalizeVendAction("rest", "api.github.com", restAt(path));
    for (const [a, b] of [
      [push("refs/heads/feature-x"), push("refs/heads/feature-y")],
      [comment(`${P}/issues/1/comments`), comment(`${P}/issues/2/comments`)],
    ]) {
      expect(canonicalJson(a).length).toBe(canonicalJson(b).length);
      expect(hashOf(a)).not.toBe(hashOf(b));
    }
  });

  it("the tool name must be the action's tool, in both directions", () => {
    const vend = canonicalizeVendAction("git-push", "github.com", gitPush());
    expectCode(
      () => computeActionHash({ toolName: TOOLS.pushBranch, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: vend }),
      "bad_hash_input",
    );
    const push = canonicalizeAction(TOOLS.pushBranch, { branch: "feature-x" }, { repo: "example-org/example-repo", headSha: SHA40 });
    expectCode(
      () => computeActionHash({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: push }),
      "bad_hash_input",
    );
  });

  it("a tool-call name carrying vend fields is still a tool-call action (its own name is hashed, never the vend's)", () => {
    const a = canonicalizeVendAction("git-push", "github.com", gitPush());
    const h1 = hashOf(a);
    const h2 = computeActionHash({
      toolName: TOOLS.kbShareCreate,
      workspaceId: WORKSPACE_ID,
      conversationId: CONVERSATION_ID,
      action: { ...a, tool: TOOLS.kbShareCreate } as never,
    });
    expect(h2).not.toBe(h1);
  });

  it("hashes a git-push vend action to the externally computed HMAC (known answer, test pepper)", () => {
    // Computed OUTSIDE this codebase (python hmac/hashlib over the hand-written literal below), with the same KAT pepper as
    // canonical.test.ts: key = HKDF-SHA256(pepper, salt empty, info "soleur:approval-request:action-sha256:v1"), hash = HMAC.
    vi.stubEnv("SENTRY_USERID_PEPPER", "kat-pepper-0123456789abcdef");
    const KAT_TEXT =
      '{"action":{"fields":{"capabilities":["report-status","side-band-64k"],"host":"github.com","kind":"git-push",' +
      '"push_options":[],"repository":"example-org/example-repo","updates":[{"new":"a91c3e2a91c3e2a91c3e2a91c3e2a91c3e2a91c3",' +
      '"old":"0000000000000000000000000000000000000000","ref":"refs/heads/feature-x"}]},"tool":"mcp__soleur_platform__credential_vend","v":1},' +
      '"conversation_id":"00000000-0000-4000-8000-000000000003","tool_name":"mcp__soleur_platform__credential_vend",' +
      '"workspace_id":"00000000-0000-4000-8000-000000000001"}';
    const KAT_HASH = "b38ce96972a363d499b043730b013d18f62b1d5caaeff397ce4d4e98ff89ba8d";
    const action = canonicalizeVendAction("git-push", "github.com", gitPush());
    expect(canonicalJson({ tool_name: CREDENTIAL_VEND_TOOL, workspace_id: WORKSPACE_ID, conversation_id: CONVERSATION_ID, action })).toBe(KAT_TEXT);
    expect(hashOf(action)).toBe(KAT_HASH);
  });

  it("hashes a non-fast-forward update to the externally computed HMAC (known answer, CTO F51)", () => {
    // Computed OUTSIDE this codebase the same way as the KAT above (python hmac/hashlib, same pepper and HKDF info).
    vi.stubEnv("SENTRY_USERID_PEPPER", "kat-pepper-0123456789abcdef");
    const KAT_TEXT =
      '{"action":{"fields":{"capabilities":["report-status","side-band-64k"],"host":"github.com","kind":"git-push",' +
      '"push_options":[],"repository":"example-org/example-repo","updates":[{"fast_forward":"no","new":"a91c3e2a91c3e2a91c3e2a91c3e2a91c3e2a91c3",' +
      '"old":"b82d4f3b82d4f3b82d4f3b82d4f3b82d4f3b82d4","ref":"refs/heads/feature-x"}]},"tool":"mcp__soleur_platform__credential_vend","v":1},' +
      '"conversation_id":"00000000-0000-4000-8000-000000000003","tool_name":"mcp__soleur_platform__credential_vend",' +
      '"workspace_id":"00000000-0000-4000-8000-000000000001"}';
    const KAT_HASH = "4bf0200d756ca9b2c468499bbfeaf56d7a03de5ef4eb93caa707400381d82534";
    const action = canonicalizeVendAction("git-push", "github.com", {
      ...gitPush(),
      updates: [{ ref: "refs/heads/feature-x", old: SHA40_B, new: SHA40, fast_forward: "no" }],
    });
    expect(canonicalJson({ tool_name: CREDENTIAL_VEND_TOOL, workspace_id: WORKSPACE_ID, conversation_id: CONVERSATION_ID, action })).toBe(KAT_TEXT);
    expect(hashOf(action)).toBe(KAT_HASH);
  });
});

// #11637 PR-3a (CTO F51): whether an update of an existing branch keeps its history is part of the hashed action, so the card
// can show a force-push from the action alone. Required on an update, forbidden on a create or a delete (they have no history
// to keep), and every value hashes differently.
describe("canonicalizeVendAction: fast_forward (CTO F51)", () => {
  const update = (over: Record<string, unknown>) => ({ ...gitPush(), updates: [{ ref: "refs/heads/main", old: SHA40_B, new: SHA40, ...over }] });
  it("an update of an existing branch accepts yes, no and unknown, and each hashes differently", () => {
    const hashes = (["yes", "no", "unknown"] as const).map((v) => hashOf(canonicalizeVendAction("git-push", "github.com", update({ fast_forward: v }))));
    expect(new Set(hashes).size).toBe(3);
  });
  it("an update without it is refused", () => {
    expectCode(() => canonicalizeVendAction("git-push", "github.com", update({})), "invalid_input");
  });
  it("any other value is refused", () => {
    for (const v of [true, false, "Yes", "", null, 1, "maybe", undefined]) expectCode(() => canonicalizeVendAction("git-push", "github.com", update({ fast_forward: v })), "invalid_input");
  });
  it("a create (all-zero old) or a delete (all-zero new) carrying it is refused, whatever its value", () => {
    for (const v of ["yes", "no", "unknown"]) {
      expectCode(() => canonicalizeVendAction("git-push", "github.com", update({ old: ZERO40, fast_forward: v })), "invalid_input");
      expectCode(() => canonicalizeVendAction("git-push", "github.com", update({ new: ZERO40, fast_forward: v })), "invalid_input");
      expectCode(() => canonicalizeVendAction("git-push", "github.com", update({ old: "0".repeat(64), new: "d".repeat(64), fast_forward: v })), "invalid_input");
    }
  });
  it("a create and a delete without it are accepted", () => {
    expect(canonicalizeVendAction("git-push", "github.com", update({ old: ZERO40 })).fields.updates).toHaveLength(1);
    expect(canonicalizeVendAction("git-push", "github.com", update({ new: ZERO40 })).fields.updates).toHaveLength(1);
  });
});

// #11637 PR-3a Phase A0 (CTO F8, AC-A7): `capabilities` is a set (sorted by UTF-16 code unit, duplicates refused) so a client
// that sends the same capabilities in another order asks for the same action; `push_options` is a list whose order the server
// sees, so it stays as sent.
describe("canonicalizeVendAction: capabilities set, push_options list (AC-A7)", () => {
  it("capabilities are stored sorted by code unit, whatever order they arrive in", () => {
    const a = canonicalizeVendAction("git-push", "github.com", { ...gitPush(), capabilities: ["b", "B", "a"] });
    // Code-unit order puts "B" (0x42) before "a" (0x61); a locale sort would not.
    expect(a.fields.capabilities).toEqual(["B", "a", "b"]);
    const b = canonicalizeVendAction("git-push", "github.com", { ...gitPush(), capabilities: ["a", "b", "B"] });
    expect(canonicalJson(b)).toBe(canonicalJson(a));
    expect(hashOf(b)).toBe(hashOf(a));
  });

  it("a duplicated capability is refused, never collapsed", () => {
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), capabilities: ["atomic", "atomic"] }), "invalid_input");
  });

  it("push_options keep their order, and the order changes the hash", () => {
    const ab = canonicalizeVendAction("git-push", "github.com", { ...gitPush(), push_options: ["b", "a"] });
    expect(ab.fields.push_options).toEqual(["b", "a"]);
    const ba = canonicalizeVendAction("git-push", "github.com", { ...gitPush(), push_options: ["a", "b"] });
    expect(hashOf(ab)).not.toBe(hashOf(ba));
  });

  it("an action whose capabilities are not in set order is not hashable", () => {
    const good = canonicalizeVendAction("git-push", "github.com", { ...gitPush(), capabilities: ["a", "b"] });
    const unsorted = { ...good, fields: { ...good.fields, capabilities: ["b", "a"] } } as VendCanonicalAction;
    const duplicated = { ...good, fields: { ...good.fields, capabilities: ["a", "a"] } } as VendCanonicalAction;
    expectCode(() => hashOf(unsorted), "bad_hash_input");
    expectCode(() => hashOf(duplicated), "bad_hash_input");
    expect(hashOf(good)).toMatch(/^[0-9a-f]{64}$/);
  });
});

// #11637 PR-3a task 5.3 (plan item 9, AC-A13): each refusal is proven RED against its mutant in
// test/approval-guard1-mutation.test.sh (rows G1-CV*), and each sits beside a must-pass control.
describe("canonicalizeVendAction: printable push options, the owner cap and lowercase halves (AC-A13)", () => {
  it.each([
    ["a space", "ci skip"],
    ["a non-ASCII letter", "ci.sk\u00efp"],
    ["a DEL byte", "ci.skip\x7f"],
  ])("a push option with %s throws", (_n, option) => {
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), push_options: ["ci.skip", option] }), "invalid_input");
  });
  it("must-pass: printable-ASCII push options are kept as sent", () => {
    const push_options = ["ci.skip", "merge_request.target=main"];
    expect(canonicalizeVendAction("git-push", "github.com", { ...gitPush(), push_options }).fields.push_options).toEqual(push_options);
  });

  const inBothKinds = (repository: string, ok: boolean) => {
    const git = () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), repository });
    const api = () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), repository, path: `/repos/${repository}/pulls` });
    for (const build of [git, api]) {
      if (ok) expect(build().fields.repository).toBe(repository);
      else expectCode(build, "invalid_input");
    }
  };
  it("an owner of 40 characters throws in both kinds (GitHub's maximum is 39)", () => {
    inBothKinds(`${"e".repeat(40)}/example-repo`, false);
  });
  it("must-pass: an owner of 39 characters is accepted in both kinds", () => {
    inBothKinds(`${"e".repeat(39)}/example-repo`, true);
  });
  it.each([
    ["the owner", "example-Org/example-repo"],
    ["the name", "example-org/example-Repo"],
  ])("an uppercase letter in %s half throws in both kinds", (_n, repository) => {
    inBothKinds(repository, false);
  });
  it("must-pass: the same repository in lowercase is accepted in both kinds", () => {
    inBothKinds("example-org/example-repo", true);
  });
});
