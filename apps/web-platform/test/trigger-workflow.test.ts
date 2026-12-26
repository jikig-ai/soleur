/**
 * The workflow start (#1928, #14595): one request over the REAL `github-api` with only `fetch` replaced, what each answer
 * is taken to mean, and the read of the run GitHub named. The approval checks before it are in github-tools-workflow-grant.
 */
import { generateKeyPairSync } from "crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});

process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
process.env.CUSTOMER_GITHUB_APP_ID = "12346";
process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;

import { describe, test, expect, vi, beforeEach, afterAll, afterEach } from "vitest";

const { log, reportOp } = vi.hoisted(() => ({ log: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() }, reportOp: vi.fn() }));
vi.mock("@/server/logger", () => ({ createChildLogger: () => log, default: log }));
vi.mock("@/server/approval/ops", () => ({ reportApprovalOp: reportOp }));

vi.mock("@/server/github/customer-bindings", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));

const mockFetch = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = mockFetch as unknown as typeof fetch;

afterAll(() => {
  globalThis.fetch = originalFetch;
});

import { createRateLimiter, triggerWorkflow } from "../server/trigger-workflow";

const A = "a".repeat(40);
const B = "b".repeat(40);
const TOOL = "mcp__soleur_platform__github_trigger_workflow";
const SAME = "GitHub reports that this run used the approved commit. Tell the user.";
const DIFFERENT =
  "GitHub reports that this run used a different commit than the approved one. Tell the user now: give them runCommit and the run link, or the run id if there is no link. The approved commit is COMMIT on the card. Do not start another run unless the user asks.";
const UNCONFIRMED =
  "The run was started, but the commit it used could not be confirmed. Give the user the run link if there is one; otherwise point to the workflow's runs on GitHub. They can compare the run's commit with COMMIT on the card. If there is a runId, you can look for that run with github_read_ci_status, which lists recent runs only, and tell the user its commit.";
const URL_200 = "https://github.com/alice/my-repo/actions/runs/200";

type Reply = { status: number; body?: unknown } | Error;
const res = (r: Exclude<Reply, Error>) => ({
  ok: r.status >= 200 && r.status < 300,
  status: r.status,
  json: async () => {
    if (r.body === undefined) throw new SyntaxError("no body");
    return r.body;
  },
  text: async () => "",
});
const started = { workflow_run_id: 200, run_url: "x", html_url: URL_200 };
const run = (over: Record<string, unknown> = {}) => ({ id: 200, workflow_id: 42, head_sha: A, status: "queued", ...over });

let installationId = 5000;
/** Routes fetch by URL: the token mint, the start, and the run read (one reply per try; the last one repeats). */
function github(start: Reply, reads: Array<Reply | "hang"> = []) {
  let n = 0;
  mockFetch.mockImplementation(async (url: string, init?: RequestInit) => {
    if (url.includes("/access_tokens")) return res({ status: 201, body: { token: "ghs_test_token", expires_at: new Date(Date.now() + 3_600_000).toISOString() } });
    const reply = url.endsWith("/dispatches") ? start : reads[Math.min(n++, reads.length - 1)];
    if (reply === "hang") return new Promise((_r, rej) => init?.signal?.addEventListener("abort", () => rej(init.signal!.reason)));
    if (reply instanceof Error) throw reply;
    return res(reply);
  });
}
const calls = (part: string) => mockFetch.mock.calls.filter((c) => String(c[0]).includes(part));
const trigger = (over: Partial<Parameters<typeof triggerWorkflow>[0]> = {}) =>
  triggerWorkflow({ installationId: installationId++, owner: "alice", repo: "my-repo", workflowId: 42, ref: "main", approvedCommit: undefined, workspaceId: "ws-1", ...over });
const ops = () => reportOp.mock.calls.map(([op, , ctx]) => [op, (ctx as { extra?: unknown }).extra]);
/** Runs `p` to its end under fake timers, so the waits between reads take no real time. */
async function settle<T>(p: Promise<T>): Promise<T> {
  let done = false;
  p.finally(() => { done = true; }).catch(() => {});
  for (let i = 0; i < 400 && !done; i++) await vi.advanceTimersByTimeAsync(50);
  return p;
}

beforeEach(() => {
  vi.useFakeTimers();
  mockFetch.mockReset();
  reportOp.mockReset();
  log.warn.mockReset();
  log.info.mockReset();
});
afterEach(() => {
  vi.useRealTimers();
});

describe("the start request", () => {
  test("is one POST that names the approved ref and asks for the run it creates", async () => {
    github({ status: 200, body: started });
    await settle(trigger({ inputs: { deploy_env: "staging" } }));
    const [[url, init]] = calls("/dispatches");
    expect(url).toBe("https://api.github.com/repos/alice/my-repo/actions/workflows/42/dispatches");
    expect(init.method).toBe("POST");
    expect(init.redirect).toBe("manual");
    expect(JSON.parse(init.body)).toEqual({ ref: "main", inputs: { deploy_env: "staging" }, return_run_details: true });
    expect(calls("/dispatches")).toHaveLength(1);
  });

  test("empty inputs are left out", async () => {
    github({ status: 200, body: started });
    await settle(trigger({ inputs: {} }));
    expect(JSON.parse(calls("/dispatches")[0][1].body)).toEqual({ ref: "main", return_run_details: true });
  });

  test.each([500, 502, 408])("HTTP %i: sent once, and the run may exist", async (status) => {
    github({ status });
    expect(await settle(trigger())).toEqual({ kind: "unknown" });
    expect(calls("/dispatches")).toHaveLength(1);
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "http", stage: "start", status, path: "legacy" }]]);
  });

  test("no answer: sent once, and the run may exist", async () => {
    github(new TypeError("fetch failed"));
    expect(await settle(trigger({ approvedCommit: A }))).toEqual({ kind: "unknown" });
    expect(calls("/dispatches")).toHaveLength(1);
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "no_answer", stage: "start", path: "grant" }]]);
  });

  test("a network fault is reported with the innermost cause and the workspace", async () => {
    const dns = Object.assign(new Error("getaddrinfo"), { code: "ENOTFOUND" });
    github(new TypeError("fetch failed", { cause: dns }));
    await settle(trigger({ approvedCommit: A }));
    expect(reportOp.mock.calls).toHaveLength(1);
    expect(reportOp.mock.calls[0][1]).toBe(dns);
    expect(reportOp.mock.calls[0][2]).toMatchObject({ workspaceId: "ws-1" });
  });

  test.each([307, 400, 401, 403, 404, 422, 429])("HTTP %i: refused, nothing started", async (status) => {
    github({ status });
    expect(await settle(trigger())).toEqual({ kind: "not_started", cause: "refused", status });
    expect(ops()).toEqual([["workflowNotStarted", { cause: "refused", status, path: "legacy" }]]);
  });

  test("a network fault before the request is reported with its innermost cause", async () => {
    const dns = Object.assign(new Error("getaddrinfo"), { code: "ENOTFOUND" });
    mockFetch.mockRejectedValue(new TypeError("fetch failed", { cause: dns }));
    expect(await settle(trigger({ approvedCommit: A }))).toEqual({ kind: "not_started", cause: "not_sent" });
    expect(reportOp.mock.calls.map((c) => [c[0], c[1]])).toEqual([["workflowNotStarted", dns]]);
  });

  test("a failed token mint sends nothing", async () => {
    mockFetch.mockImplementation(async () => res({ status: 404, body: {} }));
    expect(await settle(trigger({ approvedCommit: A }))).toEqual({ kind: "not_started", cause: "not_sent" });
    expect(calls("/dispatches")).toHaveLength(0);
    expect(ops()).toEqual([["workflowNotStarted", { cause: "not_sent", path: "grant" }]]);
  });
});

describe("a start without an approved commit (the approval flow did not run)", () => {
  test("reports the run GitHub named and reads nothing else", async () => {
    github({ status: 200, body: started });
    expect(await settle(trigger())).toEqual({ kind: "started", result: { runId: 200, status: "dispatched", url: URL_200 } });
    expect(calls("/actions/runs")).toHaveLength(0);
    expect(ops()).toEqual([]);
  });

  test.each([
    ["no details", { status: 204 }],
    ["an unreadable body", { status: 200 }],
    ["a run id that is not a positive integer", { status: 200, body: { ...started, workflow_run_id: "200/../x" } }],
  ])("%s: started, without a run id", async (_name, reply) => {
    github(reply);
    expect(await settle(trigger())).toEqual({ kind: "started", result: { runId: null, status: "dispatched", url: null } });
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "bad_shape", stage: "start", path: "legacy" }]]);
  });

  test("an answer cut off after GitHub accepted the start: started, and the report keeps the fault", async () => {
    const cut = Object.assign(new Error("other side closed"), { code: "UND_ERR_SOCKET" });
    mockFetch.mockImplementation(async (url: string) =>
      url.includes("/access_tokens")
        ? res({ status: 201, body: { token: "ghs_test_token", expires_at: new Date(Date.now() + 3_600_000).toISOString() } })
        : { ...res({ status: 200, body: started }), json: async () => { throw new TypeError("terminated", { cause: cut }); }, text: async () => { throw new TypeError("terminated", { cause: cut }); } });
    expect(await settle(trigger())).toEqual({ kind: "started", result: { runId: null, status: "dispatched", url: null } });
    expect(reportOp.mock.calls.map((c) => [c[0], c[1]])).toEqual([["workflowRunUnconfirmed", cut]]);
  });

  test.each([
    ["another repository", "https://github.com/alice/other/actions/runs/200"],
    ["a repository that only starts with the name", "https://github.com/alice/my-repo-2/actions/runs/200"],
    ["another host", "https://github.com.example.com/alice/my-repo/actions/runs/200"],
    ["no https", "http://github.com/alice/my-repo/actions/runs/200"],
    ["not a string", 7],
  ])("a link to %s is dropped", async (_name, html_url) => {
    github({ status: 200, body: { ...started, html_url } });
    expect(await settle(trigger())).toEqual({ kind: "started", result: { runId: 200, status: "dispatched", url: null } });
  });
});

describe("the run's commit against the approved one", () => {
  const go = () => settle(trigger({ approvedCommit: A }));

  test("same", async () => {
    github({ status: 200, body: started }, [{ status: 200, body: run() }]);
    expect(await go()).toEqual({ kind: "started", result: { runId: 200, status: "queued", url: URL_200, runCommit: A, note: SAME } });
    expect(calls("/actions/runs")[0][0]).toBe("https://api.github.com/repos/alice/my-repo/actions/runs/200");
    expect(calls("/actions/runs")[0][1].redirect).toBe("manual");
    expect(ops()).toEqual([]);
  });

  test("different: said in the result and one error op with no commit in it", async () => {
    github({ status: 200, body: started }, [{ status: 200, body: run({ head_sha: B }) }]);
    expect(await go()).toEqual({ kind: "started", result: { runId: 200, status: "queued", url: URL_200, runCommit: B, note: DIFFERENT } });
    expect(reportOp.mock.calls).toEqual([["workflowCommitDiffers", null, { toolName: TOOL, workspaceId: "ws-1", extra: { runId: 200 } }]]);
  });

  const unconfirmed = { kind: "started", result: { runId: 200, status: "dispatched", url: URL_200, runCommit: null, note: UNCONFIRMED } };

  test("a run that is not readable yet is read again, at most three times", async () => {
    github({ status: 200, body: started }, [{ status: 404 }, { status: 404 }, { status: 200, body: run() }]);
    expect(await go()).toMatchObject({ result: { note: SAME } });
    expect(calls("/actions/runs")).toHaveLength(3);
    mockFetch.mockReset();
    github({ status: 200, body: started }, [{ status: 404 }]);
    expect(await go()).toEqual(unconfirmed);
    expect(calls("/actions/runs")).toHaveLength(3);
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "http", stage: "read", status: 404, tries: 3, path: "grant" }]]);
  });

  test("another refusal is not read again", async () => {
    github({ status: 200, body: started }, [{ status: 403 }]);
    expect(await go()).toEqual(unconfirmed);
    expect(calls("/actions/runs")).toHaveLength(1);
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "http", stage: "read", status: 403, tries: 1, path: "grant" }]]);
  });

  test("a network fault on the read is not a confirmation and is reported with its innermost cause", async () => {
    const reset = Object.assign(new Error("reset"), { code: "ECONNRESET" });
    github({ status: 200, body: started }, [new TypeError("fetch failed", { cause: reset })]);
    expect(await go()).toEqual(unconfirmed);
    const [[op, fault, ctx]] = reportOp.mock.calls;
    expect([op, fault]).toEqual(["workflowRunUnconfirmed", reset]);
    expect(ctx.extra).toEqual({ cause: "transport", stage: "read", tries: 1, path: "grant" });
  });

  test("a read that hangs ends after ten seconds", async () => {
    github({ status: 200, body: started }, ["hang"]);
    const p = trigger({ approvedCommit: A });
    let done = false;
    void p.then(() => { done = true; });
    await vi.advanceTimersByTimeAsync(9_900);
    expect(calls("/actions/runs")).toHaveLength(1);
    expect(done).toBe(false);
    await vi.advanceTimersByTimeAsync(200);
    expect(await p).toEqual(unconfirmed);
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "timeout", stage: "read", tries: 1, path: "grant" }]]);
  });

  test.each([
    ["another run", { id: 201 }],
    ["another workflow", { workflow_id: 43 }],
    ["a commit that is not a full id", { head_sha: "abc123" }],
    ["no commit", { head_sha: undefined }],
  ])("%s is not a confirmation", async (_name, over) => {
    github({ status: 200, body: started }, [{ status: 200, body: run(over) }]);
    expect(await go()).toEqual(unconfirmed);
    expect(ops()).toEqual([["workflowRunUnconfirmed", { cause: "bad_shape", stage: "read", tries: 1, path: "grant" }]]);
  });

  test("a status that is not listed is not shown and does not hide the commit", async () => {
    github({ status: 200, body: started }, [{ status: 200, body: run({ status: "done <b>", head_sha: B }) }]);
    expect(await go()).toMatchObject({ result: { status: "dispatched", runCommit: B, note: DIFFERENT } });
    expect(reportOp.mock.calls.map((c) => c[0])).toEqual(["workflowCommitDiffers"]);
  });

  test("a start whose answer names no run: started, not confirmed, nothing read", async () => {
    github({ status: 204 });
    expect(await go()).toEqual({ kind: "started", result: { runId: null, status: "dispatched", url: null, runCommit: null, note: UNCONFIRMED } });
    expect(calls("/actions/runs")).toHaveLength(0);
  });
});

describe("the log line of a start", () => {
  test("is a WARN with ids and closed values only", async () => {
    github({ status: 200, body: started }, [{ status: 200, body: run({ head_sha: B }) }]);
    await settle(trigger({ approvedCommit: A, ref: "secret-branch" }));
    github({ status: 200, body: started });
    await settle(trigger());
    const dispatched = (calls: unknown[][]) => calls.filter((c) => c[1] === "Workflow dispatched").map((c) => c[0]);
    const lines = dispatched(log.warn.mock.calls);
    expect(lines).toEqual([
      { runId: 200, outcome: "different", path: "grant" },
      { runId: 200, outcome: "not_checked", path: "legacy" },
    ]);
    expect(dispatched(log.info.mock.calls)).toEqual([]);
    expect(JSON.stringify([log.warn.mock.calls, log.error.mock.calls])).not.toMatch(/secret-branch/);
  });
});

describe("the session limit", () => {
  test("ten slots; the eleventh reservation is refused", () => {
    const limiter = createRateLimiter();
    for (let i = 0; i < 10; i++) expect(limiter.reserve()).not.toBeNull();
    expect(limiter.reserve()).toBeNull();
    expect(limiter.remaining()).toBe(0);
  });

  test("a released slot is free again, once", () => {
    const limiter = createRateLimiter(2);
    const release = limiter.reserve()!;
    limiter.reserve();
    release();
    release();
    expect(limiter.remaining()).toBe(1);
  });
});
