/**
 * The resolver behind a workflow approval (#14595, ADR-309): one branch or tag name to one commit, or a closed refusal.
 * `githubApiPost` is the only seam; nothing here reaches GitHub.
 */
import { buildSchema, graphql } from "graphql";
import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";

const { post } = vi.hoisted(() => ({ post: vi.fn() }));
vi.mock("@/server/github-api", () => ({ githubApiPost: post }));

import { WorkflowRefError } from "@/server/approval/canonical";
import { resolveWorkflowRefCommit, WORKFLOW_REF_DEADLINE_MS } from "@/server/workflow-ref";

const A = "a".repeat(40);
const B = "b".repeat(40);
type Ref = { prefix: string; name: string; target: unknown };
const commit = (oid: string) => ({ __typename: "Commit", oid });
const branch = (name: string, target: unknown = commit(A)): Ref => ({ prefix: "refs/heads/", name, target });
const tag = (name: string, target: unknown = commit(A)): Ref => ({ prefix: "refs/tags/", name, target });
const answer = (b: Ref | null, t: Ref | null) => ({ data: { repository: { branch: b, tag: t } } });

const resolve = (over: Partial<Parameters<typeof resolveWorkflowRefCommit>[0]> = {}) =>
  resolveWorkflowRefCommit({ installationId: 1, owner: "acme", repo: "app", ref: "main", ...over });
async function refusal(p: Promise<unknown>): Promise<{ code: string; stage?: string; status?: number }> {
  const err = await p.then(() => { throw new Error("expected a refusal"); }, (e: unknown) => e);
  expect(err).toBeInstanceOf(WorkflowRefError);
  const { code, stage, status } = err as WorkflowRefError;
  return { code, ...(stage !== undefined ? { stage } : {}), ...(status !== undefined ? { status } : {}) };
}

beforeEach(() => {
  post.mockReset();
});
afterEach(() => {
  vi.useRealTimers();
});

describe("names that resolve", () => {
  test("a branch", async () => {
    post.mockResolvedValue(answer(branch("main"), null));
    await expect(resolve()).resolves.toBe(A);
  });
  test("a branch with slashes", async () => {
    post.mockResolvedValue(answer({ prefix: "refs/heads/feat/x/", name: "y", target: commit(A) }, null));
    await expect(resolve({ ref: "feat/x/y" })).resolves.toBe(A);
  });
  test("a lightweight tag", async () => {
    post.mockResolvedValue(answer(null, tag("v1")));
    await expect(resolve({ ref: "v1" })).resolves.toBe(A);
  });
  test("an annotated tag gives the commit, not the tag object", async () => {
    post.mockResolvedValue(answer(null, tag("v2", { __typename: "Tag", oid: B, target: commit(A) })));
    await expect(resolve({ ref: "v2" })).resolves.toBe(A);
  });
});

describe("the query", () => {
  test("names travel as variables, renames are not followed, and GitHub's text stays out of the log", async () => {
    post.mockResolvedValue(answer(branch("main"), null));
    await resolve();
    expect(post).toHaveBeenCalledTimes(1);
    const [installationId, path, body, method, opts] = post.mock.calls[0];
    expect([installationId, path, method]).toEqual([1, "/graphql", "POST"]);
    expect(body.variables).toEqual({ owner: "acme", repo: "app", branch: "refs/heads/main", tag: "refs/tags/main" });
    expect(body.query).toContain("followRenames: false");
    expect(body.query).not.toMatch(/acme|main/);
    expect(opts.scrub).toBe(true);
    expect(opts.signal).toBeInstanceOf(AbortSignal);
  });
});

describe("the query, run against a small copy of GitHub's schema", () => {
  const schema = buildSchema(`
    interface GitObject { oid: String! }
    type Commit implements GitObject { oid: String! }
    type Tag implements GitObject { oid: String! target: GitObject! }
    type Ref { prefix: String! name: String! target: GitObject }
    type Repository { ref(qualifiedName: String!): Ref }
    type Query { repository(owner: String!, name: String!, followRenames: Boolean): Repository }
  `);
  const refs: Record<string, Ref> = {
    "refs/heads/main": branch("main"),
    "refs/tags/v1": tag("v1"),
    "refs/tags/v2": tag("v2", { __typename: "Tag", oid: B, target: commit(A) }),
    "refs/heads/both": branch("both"),
    "refs/tags/both": tag("both"),
  };
  beforeEach(() => {
    post.mockImplementation(async (_id: number, _path: string, body: { query: string; variables: Record<string, string> }) => {
      const out = await graphql({
        schema,
        source: body.query,
        variableValues: body.variables,
        rootValue: { repository: () => ({ ref: (q: { qualifiedName: string }) => refs[q.qualifiedName] ?? null }) },
      });
      return JSON.parse(JSON.stringify(out));
    });
  });
  test.each([["a branch", "main"], ["a lightweight tag", "v1"], ["an annotated tag", "v2"]])("%s", async (_label, ref) => {
    await expect(resolve({ ref })).resolves.toBe(A);
  });
  test("a shared name and a missing name are refused", async () => {
    expect(await refusal(resolve({ ref: "both" }))).toEqual({ code: "ref_ambiguous" });
    expect(await refusal(resolve({ ref: "gone" }))).toEqual({ code: "ref_not_found" });
  });
});

describe("refused without asking GitHub", () => {
  test.each([
    ["not a string", 7],
    ["missing", undefined],
    ["empty", ""],
    ["over the length limit", "x".repeat(256)],
    ["a full refs/ path", "refs/heads/main"],
    ["a heads/ path", "heads/main"],
    ["a tags/ path", "tags/v1"],
    ["a commit", A],
    ["a commit in capitals", "A".repeat(40)],
  ])("%s", async (_label, ref) => {
    expect(await refusal(resolve({ ref }))).toEqual({ code: "ref_not_found" });
    expect(post).not.toHaveBeenCalled();
  });
  test("no installation", async () => {
    expect(await refusal(resolve({ installationId: null }))).toEqual({ code: "no_installation" });
    expect(post).not.toHaveBeenCalled();
  });
  test("a caller that already stopped", async () => {
    expect(await refusal(resolve({ signal: AbortSignal.abort() }))).toEqual({ code: "aborted" });
    expect(post).not.toHaveBeenCalled();
  });
});

describe("answers that are refused", () => {
  test("no such name", async () => {
    post.mockResolvedValue(answer(null, null));
    expect(await refusal(resolve())).toEqual({ code: "ref_not_found" });
  });
  test("a branch and a tag share the name, even at the same commit", async () => {
    post.mockResolvedValue(answer(branch("main"), tag("main")));
    expect(await refusal(resolve())).toEqual({ code: "ref_ambiguous" });
  });
  test.each([
    ["another spelling of the branch", answer(branch("Main"), null)],
    ["another tag", answer(null, tag("main2"))],
  ])("%s does not count", async (_label, a) => {
    post.mockResolvedValue(a);
    expect(await refusal(resolve())).toEqual({ code: "ref_not_found" });
  });
  test.each([
    ["a tag of a tag", tag("main", { __typename: "Tag", oid: B, target: { __typename: "Tag", oid: B } })],
    ["a tag of a tree", tag("main", { __typename: "Tree", oid: B })],
  ])("%s is a name that cannot be used", async (_label, t) => {
    post.mockResolvedValue(answer(null, t));
    expect(await refusal(resolve())).toEqual({ code: "ref_not_found" });
  });
  test.each([
    ["errors, even beside data", { ...answer(branch("main"), null), errors: [{ message: "x" }] }, "graphql"],
    ["a rate limit", { data: null, errors: [{ type: "RATE_LIMITED", message: "x" }] }, "rate_limit"],
    ["errors without a list", { data: null, errors: {} }, "graphql"],
    ["a null repository", { data: { repository: null } }, "graphql"],
    ["no answer body", null, "shape"],
    ["no data", {}, "shape"],
    ["a repository without the two names", { data: { repository: {} } }, "shape"],
    ["a branch target that is not a commit", answer(branch("main", { __typename: "Tree", oid: A }), null), "shape"],
    ["a branch target that is a tag object", answer(branch("main", { __typename: "Tag", oid: B, target: commit(A) }), null), "shape"],
    ["a node without its name", { data: { repository: { branch: { prefix: "refs/heads/", target: commit(A) }, tag: null } } }, "shape"],
    ["a tag node without its name", { data: { repository: { branch: null, tag: { prefix: "refs/tags/", target: commit(A) } } } }, "shape"],
    ["a node without its prefix", { data: { repository: { branch: { name: "main", target: commit(A) }, tag: null } } }, "shape"],
    ["an oid that is not a commit id", answer(branch("main", commit("abc")), null), "shape"],
    ["a missing target", answer(branch("main", null), null), "shape"],
  ])("%s is a failed read", async (_label, a, stage) => {
    post.mockResolvedValue(a);
    expect(await refusal(resolve())).toEqual({ code: "github_failed", stage });
  });
});

describe("transport failures", () => {
  test("an HTTP answer keeps its status only", async () => {
    post.mockRejectedValue(Object.assign(new Error("GitHub said secret"), { name: "GitHubApiError", statusCode: 502 }));
    expect(await refusal(resolve())).toEqual({ code: "github_failed", stage: "http", status: 502 });
  });
  test("any other throw, a failed token mint included, is transport and carries no foreign text", async () => {
    post.mockRejectedValue(new Error("mint failed for acme"));
    const err = await resolve().catch((e: unknown) => e as WorkflowRefError);
    expect(err).toMatchObject({ name: "WorkflowRefError", code: "github_failed", stage: "transport" });
    expect((err as Error).message).not.toMatch(/acme|mint/);
  });
});

describe("the deadline and the caller's signal", () => {
  test("the deadline is ten seconds", () => {
    expect(WORKFLOW_REF_DEADLINE_MS).toBe(10_000);
  });
  test("a transport that never settles and ignores its signal ends at the deadline", async () => {
    vi.useFakeTimers();
    post.mockReturnValue(new Promise(() => {}));
    const p = refusal(resolve());
    await vi.advanceTimersByTimeAsync(WORKFLOW_REF_DEADLINE_MS - 1);
    expect(post.mock.calls[0][4].signal.aborted).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect(await p).toEqual({ code: "github_timeout" });
    expect(post.mock.calls[0][4].signal.aborted).toBe(true);
    expect(vi.getTimerCount()).toBe(0);
  });
  test("a transport that rejects because the deadline fired is still a timeout", async () => {
    post.mockImplementation((_i, _p, _b, _m, opts: { signal: AbortSignal }) => new Promise((_r, rej) => opts.signal.addEventListener("abort", () => rej(new TypeError("fetch failed")))));
    expect(await refusal(resolve({ deadlineMs: 5 }))).toEqual({ code: "github_timeout" });
  });
  test("the caller stopping wins over what the transport threw", async () => {
    const ac = new AbortController();
    post.mockImplementation((_i, _p, _b, _m, opts: { signal: AbortSignal }) => new Promise((_r, rej) => opts.signal.addEventListener("abort", () => rej(new TypeError("fetch failed")))));
    const p = refusal(resolve({ signal: ac.signal }));
    ac.abort();
    expect(await p).toEqual({ code: "aborted" });
  });
  test("a caller that stops while the answer arrives gets no commit", async () => {
    const ac = new AbortController();
    post.mockImplementation(async () => {
      ac.abort();
      return answer(branch("main"), null);
    });
    expect(await refusal(resolve({ signal: ac.signal }))).toEqual({ code: "aborted" });
  });
  test("the timer and the listener are removed after an answer", async () => {
    vi.useFakeTimers();
    const ac = new AbortController();
    const add = vi.spyOn(ac.signal, "addEventListener");
    const remove = vi.spyOn(ac.signal, "removeEventListener");
    post.mockResolvedValue(answer(branch("main"), null));
    await resolve({ signal: ac.signal });
    expect(vi.getTimerCount()).toBe(0);
    expect(add).toHaveBeenCalledTimes(1);
    expect(remove).toHaveBeenCalledWith("abort", add.mock.calls[0][1]);
  });
});
