/**
 * #11637 PR-1 (CLO B-5): the credential broker's vend canonical action. `canonicalizeVendAction(kind, host, fields)` is the
 * only vend builder: a two-member discriminated union (`git-push`, `rest`) of strict schemas, the request host passed as
 * its own argument (the only source of `fields.host`) and checked against the one inject-host tuple. It throws only
 * `ApprovalCanonicalError` (never a ZodError that could echo a path or a query). The tool-call entry points
 * (`canonicalizeAction`, `handlerArgsKey`) refuse the vend name, and `computeActionHash` hashes a vend action only when
 * its `fields.kind` is one of the two vend kinds.
 *
 * Synthesized data only (reserved example names, UUID-shaped ids).
 */
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  ApprovalCanonicalError,
  canonicalJson,
  canonicalizeAction,
  canonicalizeVendAction,
  computeActionHash,
  handlerArgsKey,
  type VendCanonicalAction,
} from "@/server/approval/canonical";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { CONVERSATION_ID, SHA40, TOOLS, WORKSPACE_ID } from "./fixtures";

const ZERO40 = "0".repeat(40);
const SHA40_B = "b82d4f3b82d4f3b82d4f3b82d4f3b82d4f3b82d4";
const BODY_SHA = "3f".repeat(32);

const gitPush = () => ({
  repository: "example-org/example-repo",
  updates: [{ ref: "refs/heads/feature-x", old: ZERO40, new: SHA40 }],
  capabilities: ["report-status", "side-band-64k"],
  push_options: [] as string[],
});
const rest = () => ({
  method: "POST",
  repository: "example-org/example-repo",
  path: "/repos/example-org/example-repo/issues",
  query: "",
  body_sha256: BODY_SHA,
});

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

  it("rest builds the action with method, host, repository, path, query and body_sha256 (no body field)", () => {
    const a = canonicalizeVendAction("rest", "api.github.com", rest());
    expect(a.fields).toEqual({ kind: "rest", host: "api.github.com", ...rest() });
    expect(Object.keys(a.fields)).not.toContain("body");
  });

  it("every inject host is accepted, for both kinds", () => {
    for (const host of ["github.com", "api.github.com", "uploads.github.com", "codeload.github.com"]) {
      expect(canonicalizeVendAction("git-push", host, gitPush()).fields.host).toBe(host);
      expect(canonicalizeVendAction("rest", host, rest()).fields.host).toBe(host);
    }
  });

  it("an all-zero old or new sha (create / delete) and a 64-hex sha are accepted", () => {
    const f = gitPush();
    f.updates = [
      { ref: "refs/heads/a", old: ZERO40, new: SHA40 },
      { ref: "refs/heads/b", old: SHA40, new: ZERO40 },
      { ref: "refs/heads/c", old: "c".repeat(64), new: "d".repeat(64) },
    ];
    expect(canonicalizeVendAction("git-push", "github.com", f).fields.updates).toHaveLength(3);
  });

  it("the stored object is plain canonical JSON (key order of the input does not change it)", () => {
    const shuffled = { push_options: [], capabilities: ["report-status", "side-band-64k"], updates: gitPush().updates, repository: "example-org/example-repo" };
    expect(canonicalJson(canonicalizeVendAction("git-push", "github.com", shuffled))).toBe(
      canonicalJson(canonicalizeVendAction("git-push", "github.com", gitPush())),
    );
  });

  it("each method of the write set is accepted", () => {
    for (const method of ["POST", "PUT", "PATCH", "DELETE"]) {
      expect(canonicalizeVendAction("rest", "api.github.com", { ...rest(), method }).fields.method).toBe(method);
    }
  });
});

describe("canonicalizeVendAction: every field mutation flips the hash", () => {
  const base = hashOf(canonicalizeVendAction("git-push", "github.com", gitPush()));
  const restBase = hashOf(canonicalizeVendAction("rest", "api.github.com", rest()));

  const gitMutations: Array<[string, () => VendCanonicalAction]> = [
    ["host", () => canonicalizeVendAction("git-push", "codeload.github.com", gitPush())],
    ["repository", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), repository: "example-org/other-repo" })],
    ["updates[0].ref", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], ref: "refs/heads/main" }] })],
    ["updates[0].old", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], old: SHA40_B }] })],
    ["updates[0].new", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ...gitPush().updates[0], new: SHA40_B }] })],
    ["a second update", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [...gitPush().updates, { ref: "refs/tags/v1", old: ZERO40, new: SHA40_B }] })],
    ["capabilities", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), capabilities: ["report-status"] })],
    ["push_options", () => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), push_options: ["ci.skip"] })],
  ];
  it.each(gitMutations)("git-push: %s", (_name, build) => {
    expect(hashOf(build())).not.toBe(base);
  });

  const restMutations: Array<[string, () => VendCanonicalAction]> = [
    ["method", () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), method: "PUT" })],
    ["host", () => canonicalizeVendAction("rest", "uploads.github.com", rest())],
    ["repository", () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), repository: "example-org/other-repo" })],
    ["path", () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), path: "/repos/example-org/example-repo/pulls" })],
    ["query", () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), query: "per_page=1" })],
    ["body_sha256", () => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body_sha256: "4a".repeat(32) })],
  ];
  it.each(restMutations)("rest: %s", (_name, build) => {
    expect(hashOf(build())).not.toBe(restBase);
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

  it("the graphql kind, a read kind and an unknown kind throw unsupported_tool (no schema exists for them)", () => {
    for (const kind of ["graphql", "read", "unknown", "", "GIT-PUSH", "__proto__"]) {
      expectCode(() => canonicalizeVendAction(kind, "api.github.com", rest()), "unsupported_tool");
    }
  });

  it("a body field throws in both kinds (only body_sha256 binds the body)", () => {
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body: "{\"title\":\"x\"}" }), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), body: "pack" }), "invalid_input");
  });

  it("missing fields, an empty update list, a bad sha, a bad body_sha256 and a non-object throw", () => {
    const { repository: _r, ...noRepo } = gitPush();
    expectCode(() => canonicalizeVendAction("git-push", "github.com", noRepo), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [] }), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ref: "refs/heads/x", old: "abc", new: SHA40 }] }), "invalid_input");
    expectCode(() => canonicalizeVendAction("git-push", "github.com", { ...gitPush(), updates: [{ ref: "refs/heads/x", old: ZERO40, new: SHA40.toUpperCase() }] }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body_sha256: BODY_SHA.toUpperCase() }), "invalid_input");
    expectCode(() => canonicalizeVendAction("rest", "api.github.com", { ...rest(), body_sha256: "3f".repeat(31) }), "invalid_input");
    for (const bad of [null, undefined, "x", 1, [gitPush()]]) {
      expectCode(() => canonicalizeVendAction("git-push", "github.com", bad), "invalid_input");
    }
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
});
