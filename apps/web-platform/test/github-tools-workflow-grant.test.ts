/**
 * `github_trigger_workflow` and the commit the Owner approved (#14595, ADR-309): the order grant, session limit, second read,
 * session check, start. The resolver and `github-api` are the seams; `trigger-workflow` and the grants are real.
 */
import { beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({ resolve: vi.fn(), post: vi.fn(), get: vi.fn(), op: vi.fn() }));
vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  tool: (name: string, description: string, shape: unknown, handler: unknown) => ({ name, description, shape, handler }),
}));
vi.mock("@/server/github-app", () => ({ createIssue: vi.fn(), createPullRequest: vi.fn() }));
vi.mock("@/server/github-api", () => ({ githubApiPost: m.post, githubApiGet: m.get, GitHubApiError: class extends Error {} }));
vi.mock("@/server/workflow-ref", () => ({ resolveWorkflowRefCommit: m.resolve }));
vi.mock("@/server/approval/ops", () => ({ reportApprovalOp: m.op }));
vi.mock("@/server/push-branch", () => ({ pushBranch: vi.fn() }));
vi.mock("@/server/logger", () => {
  const l = { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() };
  return { createChildLogger: () => l, default: l };
});

import { WorkflowRefError } from "@/server/approval/canonical";
import { APPROVAL_ABORTED_SPENT_DENY, ExecutionGrants, putGrant } from "@/server/approval/grants";
import { buildGithubTools } from "@/server/github-tools";
import { createRateLimiter } from "@/server/trigger-workflow";

const TOOL = "mcp__soleur_platform__github_trigger_workflow";
const A = "a".repeat(40);
const B = "b".repeat(40);
const ARGS = { workflow_id: 42, ref: "main", inputs: { env: "preview" } };
const ENDING =
  "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. Do not call again unless the user asks. If they do, call with the same arguments: this asks for a new approval for the commit the name points to then.";
const MAYBE =
  "The workflow may or may not have started. Read the recent runs with github_read_ci_status and tell the user what you find. A run you find can be an older one or one started another way: the list does not show when or how a run started, so give the user its link to check. Not finding a run does not prove that nothing started. Do not start the workflow again until the user decides.";
const USED = "The approval is used: another start needs a new one.";
const CORRECT_FIRST =
  "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. The same call would probably be refused again. Ask the user what to correct (the workflow, the branch or tag, or the inputs), and do not call again until they answer. A corrected call needs a new approval.";
const LIMIT = "The limit of workflow starts for this turn is reached, so nothing was started.";
const NOT_SENT = "The start request could not be sent, so nothing was started.";
const NOT_FOUND =
  "GitHub refused the start, so nothing was started. The workflow may not exist on this branch or tag, may not allow manual starts, or may not accept these inputs.";
const ACCESS =
  "GitHub refused the start because of access or a rate limit, so nothing was started. The user can try later. If it keeps failing, the workspace Owner can check the Soleur app's access to the repository on GitHub.";
const REFUSED =
  "GitHub did not accept the start request, so nothing was started. The repository may have been renamed or moved. The workspace Owner can check the repository's name, and the Soleur app's access to it, on GitHub.";
const CHECK_CONNECTION =
  "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. The same call would probably be refused again. Ask the user to have the repository checked on GitHub first, and do not call again until they answer. Another start needs a new approval.";

type Res = { isError?: true; content: Array<{ text: string }> };
function setup(over: { limiter?: ReturnType<typeof createRateLimiter>; enforcing?: boolean } = {}) {
  const grants = new ExecutionGrants();
  grants.enforcing = over.enforcing ?? true;
  const limiter = over.limiter ?? createRateLimiter();
  const session = new AbortController();
  const built = buildGithubTools({
    installationId: 7,
    owner: "acme",
    repo: "app",
    defaultBranch: "main",
    workspacePath: "/tmp/ws",
    workflowRateLimiter: limiter,
    grants,
    sessionSignal: session.signal,
  });
  const t = built.tools.find((x) => x.name === "github_trigger_workflow") as unknown as {
    description: string;
    shape: { ref: { description?: string } };
    handler: (a: typeof ARGS) => Promise<Res>;
  };
  return {
    grants,
    limiter,
    session,
    tool: t,
    approve: (headSha: string | undefined = A, args = ARGS) => putGrant(grants, TOOL, args, { workspaceId: "ws", headSha }),
    call: (args = ARGS) => t.handler(structuredClone(args)),
  };
}
const text = (r: Res) => r.content[0].text;
const ops = () => m.op.mock.calls.map(([op, , ctx]) => [op, (ctx as { extra?: unknown }).extra]);
const http = (statusCode: number) => Object.assign(new Error("GitHub text"), { name: "GitHubApiError", statusCode });
const phase = (p: string) => Object.assign(new Error("x"), { name: "GitHubRequestPhaseError", phase: p });
const deferred = <T,>() => {
  let resolve!: (v: T) => void;
  const promise = new Promise<T>((r) => { resolve = r; });
  return { promise, resolve };
};
const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };

beforeEach(() => {
  for (const f of Object.values(m)) f.mockReset();
  m.resolve.mockResolvedValue(A);
  m.post.mockResolvedValue({ workflow_run_id: 200, html_url: "https://github.com/acme/app/actions/runs/200" });
  m.get.mockResolvedValue({ id: 200, workflow_id: 42, head_sha: A, status: "queued" });
});

describe("an approved start", () => {
  it("reads the approved name again, starts once with exactly the approved arguments, and reports the run's commit", async () => {
    const s = setup();
    s.approve();
    const r = await s.call();
    expect(r.isError).toBeUndefined();
    expect(JSON.parse(text(r))).toEqual({
      runId: 200,
      status: "queued",
      url: "https://github.com/acme/app/actions/runs/200",
      runCommit: A,
      note: "GitHub reports that this run used the approved commit. Tell the user.",
    });
    expect(m.resolve.mock.calls).toEqual([[{ installationId: 7, owner: "acme", repo: "app", ref: "main", signal: s.session.signal }]]);
    expect(m.post).toHaveBeenCalledTimes(1);
    expect(m.post.mock.calls[0]).toEqual([
      7,
      "/repos/acme/app/actions/workflows/42/dispatches",
      { ref: "main", inputs: { env: "preview" }, return_run_details: true },
      "POST",
      { retry: false, scrub: true, redirect: "manual" },
    ]);
    expect(s.limiter.remaining()).toBe(9);
    expect(m.op).not.toHaveBeenCalled();
  });

  it("a run whose read fails is still a start, reported as not confirmed", async () => {
    m.get.mockRejectedValue(http(403));
    const s = setup();
    s.approve();
    const r = JSON.parse(text(await s.call()));
    expect(r).toMatchObject({ runId: 200, runCommit: null });
    expect(r.note).toMatch(/could not be confirmed/);
    expect(s.limiter.remaining()).toBe(9);
  });

  it("sends the start only after the second read has finished", async () => {
    const read = deferred<string>();
    m.resolve.mockReturnValue(read.promise);
    const s = setup();
    s.approve();
    const p = s.call();
    await flush();
    expect(m.resolve).toHaveBeenCalledTimes(1);
    expect(m.post).not.toHaveBeenCalled();
    read.resolve(A);
    await p;
    expect(m.post).toHaveBeenCalledTimes(1);
  });
});

describe("refused before the start", () => {
  const nothing = (s: ReturnType<typeof setup>) => {
    expect(m.post).not.toHaveBeenCalled();
    expect(s.limiter.remaining()).toBe(10);
  };

  it("no grant for this call", async () => {
    const s = setup();
    s.approve(A, { ...ARGS, ref: "other" });
    const r = await s.call();
    expect(r.isError).toBe(true);
    expect(JSON.parse(text(r))).toEqual({
      error:
        "The approval could not be applied to this call, so this call started nothing. An identical call may have started a run. Read the recent runs with github_read_ci_status and tell the user what you find. A run you find can be an older one or one started another way: the list does not show when or how a run started, so give the user its link to check. Not finding a run does not prove that nothing started. Do not start the workflow again until the user decides.",
      code: "approval_grant_missing",
      status: 403,
    });
    expect(ops()).toEqual([["grantRefused", { reason: "grant_missing" }]]);
    expect(m.resolve).not.toHaveBeenCalled();
    nothing(s);
  });

  it("a grant without a commit is refused with no network call", async () => {
    const s = setup();
    putGrant(s.grants, TOOL, ARGS, { workspaceId: "ws" });
    const r = await s.call();
    expect(JSON.parse(text(r))).toMatchObject({ code: "workflow_ref_unverified", status: 409 });
    expect(ops()).toEqual([["grantRefused", { reason: "ref_unverified", code: "no_commit" }]]);
    expect(m.resolve).not.toHaveBeenCalled();
    nothing(s);
  });

  it("the name points to another commit", async () => {
    m.resolve.mockResolvedValue(B);
    const s = setup();
    s.approve();
    const r = await s.call();
    expect(r.isError).toBe(true);
    expect(JSON.parse(text(r))).toEqual({
      error: `The name no longer points to the approved commit, or it is now missing or shared by a branch and a tag, so nothing was started. ${ENDING}`,
      code: "workflow_ref_moved",
      status: 409,
    });
    expect(ops()).toEqual([["grantRefused", { reason: "ref_moved", code: "moved" }]]);
    expect(m.op.mock.calls[0][2]).toMatchObject({ workspaceId: "ws" });
    nothing(s);
  });

  it.each(["ref_not_found", "ref_ambiguous"] as const)("the name is gone or shared (%s)", async (code) => {
    m.resolve.mockRejectedValue(new WorkflowRefError({ code }));
    const s = setup();
    s.approve();
    expect(JSON.parse(text(await s.call())).code).toBe("workflow_ref_moved");
    expect(ops()).toEqual([["grantRefused", { reason: "ref_moved", code }]]);
    nothing(s);
  });

  it.each([
    ["github_timeout", new WorkflowRefError({ code: "github_timeout" }), { code: "github_timeout" }],
    ["github_failed", new WorkflowRefError({ code: "github_failed", stage: "http", status: 502 }), { code: "github_failed", stage: "http", status: 502 }],
    ["an unexpected throw", new Error("GitHub text"), { stage: "unexpected" }],
  ])("the second read failed (%s)", async (_name, err, detail) => {
    m.resolve.mockRejectedValue(err);
    const s = setup();
    s.approve();
    expect(JSON.parse(text(await s.call()))).toEqual({
      error: `Which commit the branch or tag points to could not be confirmed, so nothing was started. ${ENDING}`,
      code: "workflow_ref_unverified",
      status: 409,
    });
    expect(ops()).toEqual([["grantRefused", { reason: "ref_unverified", ...detail }]]);
    expect(m.op.mock.calls[0][1]).toBe("stage" in detail && detail.stage === "unexpected" ? err : null);
    nothing(s);
  });

  it("the session limit is reached", async () => {
    const s = setup({ limiter: createRateLimiter(0) });
    s.approve();
    const r = await s.call();
    expect(r.isError).toBe(true);
    expect(text(r)).toBe(`${LIMIT} ${ENDING}`);
    expect(ops()).toEqual([["workflowNotStarted", { cause: "session_limit", path: "grant" }]]);
    expect(m.op.mock.calls[0][2]).toMatchObject({ workspaceId: "ws" });
    expect(m.resolve).not.toHaveBeenCalled();
    expect(m.post).not.toHaveBeenCalled();
  });
});

describe("a session that ends", () => {
  it("during the second read: nothing is started and the approval is reported as spent", async () => {
    const read = deferred<string>();
    m.resolve.mockReturnValue(read.promise);
    const s = setup();
    s.approve();
    const p = s.call();
    await flush();
    s.session.abort();
    read.resolve(A);
    const r = await p;
    expect(r.isError).toBe(true);
    expect(text(r)).toBe(APPROVAL_ABORTED_SPENT_DENY);
    expect(m.post).not.toHaveBeenCalled();
    expect(s.limiter.remaining()).toBe(10);
    expect(ops()).toEqual([["consumedAborted", { path: "handler" }]]);
    expect(m.op.mock.calls[0][2]).toMatchObject({ workspaceId: "ws" });
  });

  it("and the read says so itself", async () => {
    m.resolve.mockRejectedValue(new WorkflowRefError({ code: "aborted" }));
    const s = setup();
    s.approve();
    expect(text(await s.call())).toBe(APPROVAL_ABORTED_SPENT_DENY);
    expect(ops()).toEqual([["consumedAborted", { path: "handler" }]]);
    expect(m.op.mock.calls[0][2]).toMatchObject({ workspaceId: "ws" });
  });

  it("after the start was sent: the run is still read and reported", async () => {
    const s = setup();
    m.post.mockImplementation(async () => {
      s.session.abort();
      return { workflow_run_id: 200, html_url: "https://github.com/acme/app/actions/runs/200" };
    });
    m.get.mockResolvedValue({ id: 200, workflow_id: 42, head_sha: B, status: "queued" });
    s.approve();
    expect(JSON.parse(text(await s.call())).runCommit).toBe(B);
    expect(m.op.mock.calls.map((c) => c[0])).toEqual(["workflowCommitDiffers"]);
  });

  it("without an approval the text does not mention one", async () => {
    const s = setup({ enforcing: false });
    s.session.abort();
    const r = await s.call();
    expect(text(r)).toBe("The session ended before the workflow was started, so nothing was started. Do not retry unless the user asks.");
    expect(m.post).not.toHaveBeenCalled();
    expect(ops()).toEqual([["workflowNotStarted", { cause: "session_ended", path: "legacy" }]]);
    expect(s.limiter.remaining()).toBe(10);
  });
});

describe("what the answer to the start means", () => {
  const rows: Array<[string, Error, string, boolean]> = [
    ["not sent", phase("not_sent"), NOT_SENT, false],
    ["404", http(404), NOT_FOUND, false],
    ["422", http(422), NOT_FOUND, false],
    ["401", http(401), ACCESS, false],
    ["403", http(403), ACCESS, false],
    ["429", http(429), ACCESS, false],
    ["400", http(400), REFUSED, false],
    ["307", http(307), REFUSED, false],
    ["408", http(408), MAYBE, true],
    ["500", http(500), MAYBE, true],
    ["502", http(502), MAYBE, true],
    ["sent without an answer", phase("sent"), MAYBE, true],
  ];
  it.each(rows)("%s", async (_name, err, opening, charged) => {
    m.post.mockRejectedValue(err);
    for (const enforcing of [true, false]) {
      m.post.mockClear();
      m.op.mockClear();
      const s = setup({ enforcing });
      if (enforcing) s.approve();
      const r = await s.call();
      expect(r.isError).toBe(true);
      // The ending belongs to an approval, and says what is left of it.
      const ending = charged ? USED : opening === NOT_FOUND ? CORRECT_FIRST : opening === REFUSED ? CHECK_CONNECTION : ENDING;
      expect(text(r)).toBe(enforcing ? `${opening} ${ending}` : opening);
      expect(m.post).toHaveBeenCalledTimes(1);
      expect(s.limiter.remaining()).toBe(charged ? 9 : 10);
      expect(m.op).toHaveBeenCalledTimes(1);
      expect(m.op.mock.calls[0][2].workspaceId).toBe(enforcing ? "ws" : undefined);
    }
  });

  it("accepted with an answer that cannot be read: started, slot used", async () => {
    m.post.mockRejectedValue(phase("accepted"));
    const s = setup();
    s.approve();
    const r = await s.call();
    expect(r.isError).toBeUndefined();
    expect(JSON.parse(text(r))).toMatchObject({ runId: null, runCommit: null });
    expect(s.limiter.remaining()).toBe(9);
  });
});

describe("the path without the approval flow", () => {
  it("starts once with no commit check and no run read", async () => {
    const s = setup({ enforcing: false });
    expect(JSON.parse(text(await s.call()))).toEqual({ runId: 200, status: "dispatched", url: "https://github.com/acme/app/actions/runs/200" });
    expect(m.resolve).not.toHaveBeenCalled();
    expect(m.get).not.toHaveBeenCalled();
  });

  it("the session limit has no approval text", async () => {
    const s = setup({ enforcing: false, limiter: createRateLimiter(0) });
    expect(text(await s.call())).toBe(LIMIT);
    expect(ops()).toEqual([["workflowNotStarted", { cause: "session_limit", path: "legacy" }]]);
  });
});

describe("more than one call", () => {
  it("two approvals one after the other: the second call reads again and refuses when the name moved", async () => {
    const s = setup();
    s.approve();
    expect((await s.call()).isError).toBeUndefined();
    m.resolve.mockResolvedValue(B);
    s.approve();
    expect(JSON.parse(text(await s.call())).code).toBe("workflow_ref_moved");
    expect(m.resolve).toHaveBeenCalledTimes(2);
    expect(m.post).toHaveBeenCalledTimes(1);
  });

  it("two approvals before two calls: one start and one refusal", async () => {
    const s = setup();
    s.approve();
    s.approve();
    const rs = await Promise.all([s.call(), s.call()]);
    expect(rs.filter((r) => r.isError)).toHaveLength(1);
    expect(m.post).toHaveBeenCalledTimes(1);
  });

  it("two parallel calls on the last session slot: one start, one limit refusal", async () => {
    const s = setup({ limiter: createRateLimiter(1) });
    const other = { ...ARGS, inputs: { env: "other" } };
    s.approve();
    s.approve(A, other);
    const rs = await Promise.all([s.call(), s.call(other)]);
    expect(rs.map((r) => (r.isError ? text(r) : "started")).sort()).toEqual([`${LIMIT} ${ENDING}`, "started"].sort());
    expect(m.post).toHaveBeenCalledTimes(1);
  });
});

describe("what the model is told about the tool", () => {
  it("names the accepted form of ref and what to do after a start without a result", () => {
    const { tool } = setup();
    expect(tool.shape.ref.description).toContain("short branch or tag name, for example main; not a path that starts with refs/, heads/ or tags/, and not a commit");
    expect(tool.description).toContain("If an earlier start has no recorded result, read the workflow's runs before asking again.");
  });
});
