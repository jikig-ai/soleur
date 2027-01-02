/**
 * #14893 Phase 2: the pull request tool of web conversations (flag `merge-tool`), on the real `github-api.ts` and `github-app.ts`
 * over a fake `fetch`, so what is asserted is what would reach GitHub, the log and Sentry.
 *
 * Held here: nothing is sent without a grant written by the gate, against another base, after the connected repository changed or
 * after Stop; the token names one repository and one permission; an open pull request of the same branch is returned instead of a
 * second one; a request with an unknown outcome is never sent twice; each failure has its own text and one report that says whose it
 * is; and no branch name, title or text of GitHub reaches a log line or an event.
 */
import { generateKeyPairSync } from "node:crypto";
import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ logs: [] as unknown[][], reports: [] as unknown[][] }));
const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  publicKeyEncoding: { type: "pkcs1", format: "pem" },
  privateKeyEncoding: { type: "pkcs1", format: "pem" },
});
process.env.GITHUB_APP_ID = "12345";
process.env.GITHUB_APP_PRIVATE_KEY = privateKey;
process.env.CUSTOMER_GITHUB_APP_ID = "12346";
process.env.CUSTOMER_GITHUB_APP_PRIVATE_KEY = privateKey;

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  tool: (name: string, description: string, schema: unknown, handler: unknown) => ({ name, description, schema, handler }),
}));
vi.mock("@/server/logger", () => {
  const rec = (...a: unknown[]) => void h.logs.push(a);
  const log = { info: rec, warn: rec, error: rec, debug: rec };
  return { default: log, createChildLogger: () => log };
});
vi.mock("@/server/observability", () => {
  const rec = (...a: unknown[]) => void h.reports.push(a);
  const warn = (err: unknown, o: object) => rec(err, { ...o, warned: true });
  return { reportSilentFallback: rec, warnSilentFallback: warn, infoSilentFallback: rec, mirrorWarnWithDebounce: rec };
});
vi.mock("@/server/github-retry", async (orig) => ({ ...(await orig<typeof import("@/server/github-retry")>()), delay: async () => {} }));
vi.mock("@/server/github/customer-bindings", async (orig) => ({
  ...(await orig<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));

import { z } from "zod/v4";
import { ExecutionGrants, putGrant } from "@/server/approval/grants";
import { handlerArgsKey } from "@/server/approval/canonical";
import type { ConnectedRepoCheck } from "@/server/connected-repo-revalidate";
import { CREATE_PULL_REQUEST_TOOL } from "@/server/approval/tools";
import { __resetApprovedPushRunsForTests, beginApprovedPushShutdown, endApprovedPushRuns, liveApprovedPushRuns } from "@/server/approved-push-runs";
import { buildWebPullRequestTool } from "@/server/web-pull-request-tool";

const BRANCH = "feat/planted-branch-name";
const TITLE = "planted title text";
const ARGS = { head: BRANCH, base: "trunk", title: TITLE, body: "planted body text" };
const SAID = "planted words of GitHub";

type Reply = { status: number; body?: unknown; raw?: string } | Error;
const WHO = { userId: "user-1", workspaceId: "ws-1", conversationId: "conv-1" };
const fetchMock = vi.fn();
const originalFetch = globalThis.fetch;
globalThis.fetch = fetchMock as unknown as typeof fetch;
afterAll(() => {
  globalThis.fetch = originalFetch;
});

let installation = 91_000;
let list: Reply[];
let create: Reply[];
let mint: Reply;
let checkRepo: () => Promise<ConnectedRepoCheck>;

const pr = (number: number, ref = BRANCH, base = "trunk", from: string | null = "Example-Org/example-repo") => ({
  number, head: { ref, repo: from === null ? null : { full_name: from } }, base: { ref: base }, html_url: "https://evil.example/x",
});
const respond = (r: Reply): Response => {
  if (r instanceof Error) throw r;
  return new Response(r.raw ?? JSON.stringify(r.body ?? { message: `${SAID} ${BRANCH}` }), { status: r.status });
};
const sent = (method: string, part: string) =>
  fetchMock.mock.calls.filter(([url, init]) => String(url).includes(part) && ((init as RequestInit | undefined)?.method ?? "GET") === method);
const creates = () => sent("POST", "/pulls");
const lists = () => sent("GET", "/pulls");
const mints = () => sent("POST", "/access_tokens");

beforeEach(() => {
  installation += 1;
  __resetApprovedPushRunsForTests();
  h.logs.length = 0;
  h.reports.length = 0;
  list = [{ status: 200, body: [] }];
  create = [{ status: 201, body: pr(7) }];
  mint = {
    status: 201,
    body: {
      token: `ghs_${"a".repeat(40)}`,
      expires_at: new Date(Date.now() + 3_600_000).toISOString(),
      permissions: { pull_requests: "write", metadata: "read" },
      repositories: [{ full_name: "Example-Org/example-repo" }],
    },
  };
  checkRepo = vi.fn(async () => ({ verdict: "current" as const }));
  fetchMock.mockReset().mockImplementation(async (url: string, init?: RequestInit) => {
    if (String(url).includes("/access_tokens")) return respond(mint);
    const queue = init?.method === "POST" ? create : list;
    return respond(queue.length > 1 ? (queue.shift() as Reply) : queue[0]);
  });
});

type Answer = { isError?: true; content: Array<{ text: string }> };
type Built = { name: string; description: string; schema: z.ZodRawShape; handler: (a: Record<string, unknown>) => Promise<Answer> };
const build = (grants: ExecutionGrants, over: { owner?: string; repo?: string } = {}) =>
  buildWebPullRequestTool({
    installationId: installation, owner: "example-org", repo: "example-repo", defaultBranch: "trunk", grants, ...WHO, checkRepo: () => checkRepo(), ...over,
  }) as unknown as Built;
/** The grant the gate writes for this call. */
const granted = (args: Record<string, unknown> = ARGS) => {
  const g = new ExecutionGrants();
  g.enforcing = true;
  putGrant(g, CREATE_PULL_REQUEST_TOOL, args, { workspaceId: "ws" });
  return g;
};
const run = async (args: Record<string, unknown> = ARGS, grants = granted(args)) => {
  const res = await build(grants).handler(args);
  return { error: res.isError === true, text: res.content[0].text };
};

/** The reports of this file, without those of the token request. */
const own = () => h.reports.map(([err, o]) => ({ err, ...(o as { feature: string; op: string; tags?: unknown; extra?: Record<string, unknown>; fingerprint?: string[]; warned?: true }) })).filter((o) => o.feature === "web-pull-request");
const aborted = () => h.reports.map(([, o]) => o as { op: string; extra: unknown }).filter((o) => o.op === "approval-consumed-aborted");

describe("the tool", () => {
  it("has the approval name, and the same key for the gate and the handler", () => {
    const t = build(new ExecutionGrants());
    expect(`mcp__soleur_platform__${t.name}`).toBe(CREATE_PULL_REQUEST_TOOL);
    expect(handlerArgsKey(CREATE_PULL_REQUEST_TOOL, z.object(t.schema).parse(ARGS))).toBe(handlerArgsKey(CREATE_PULL_REQUEST_TOOL, ARGS));
  });

  it("requires `base`, and names the branch it must be", () => {
    const schema = z.object(build(new ExecutionGrants()).schema);
    const { base: _base, ...noBase } = ARGS;
    expect(schema.safeParse(noBase).success).toBe(false);
    expect(schema.safeParse(ARGS).success).toBe(true);
    expect((schema.shape.base as z.ZodType).description).toContain("trunk");
  });
});

describe("nothing is sent", () => {
  it.each([
    ["the approval flow never ran in this session", () => new ExecutionGrants(), "flow_not_run"],
    ["the flow ran and wrote no grant for this call", () => granted({ ...ARGS, title: "another title" }), undefined],
  ])("without a grant: %s", async (_n, grants, stage) => {
    const r = await run(ARGS, grants());
    expect(r.error).toBe(true);
    expect(JSON.parse(r.text)).toMatchObject({ code: "approval_grant_missing", error: expect.stringMatching(/An identical call may have opened/) });
    expect(fetchMock).not.toHaveBeenCalled();
    expect(h.reports).toHaveLength(1);
    expect((h.reports[0][1] as { extra: Record<string, unknown> }).extra).toMatchObject({ reason: "grant_missing", ...(stage ? { stage } : {}) });
  });

  it("for a second identical call: one approval opens one pull request", async () => {
    const g = granted();
    expect((await run(ARGS, g)).error).toBe(false);
    expect((await run(ARGS, g)).error).toBe(true);
    expect(creates()).toHaveLength(1);
  });

  it.each([
    ["another base", { ...ARGS, base: "release" }, "base_not_default"],
    ["the default branch as head", { ...ARGS, head: "trunk" }, "head_invalid"],
    ["a head of another repository", { ...ARGS, head: "someone:feat" }, "head_invalid"],
  ])("with a grant but %s: refused and reported, since the gate should have refused it", async (_n, args, cls) => {
    const r = await run(args);
    expect(r.error).toBe(true);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(own().map((o) => o.tags)).toEqual([{ stage: "arguments", class: cls, refused: "none", outcome: "not_opened" }]);
  });

  it("when the connected repository changed: no advice to ask for another approval here", async () => {
    checkRepo = async () => ({ verdict: "changed" });
    const r = await run();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(/repository connected to this workspace changed/) });
    expect(r.text).toMatch(/No pull request was opened/);
    expect(r.text).toMatch(/Do not ask for another approval in this conversation/);
    expect(r.text).not.toMatch(/needs a new approval/);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(own().map((o) => o.tags)).toEqual([{ stage: "repo_check", class: "repo_changed", refused: "none", outcome: "not_opened" }]);
    expect(own()[0].warned).toBe(true);
  });

  describe("when the connection could not be confirmed", () => {
    beforeEach(() => void vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] }));
    afterEach(() => void vi.useRealTimers());

    it("twice: refused, and the report keeps the cause", async () => {
      checkRepo = vi.fn(async () => ({ verdict: "unverifiable" as const, cause: "installation_null" as const }));
      const p = run();
      await vi.advanceTimersByTimeAsync(2_000);
      expect(await p).toMatchObject({ error: true, text: expect.stringMatching(/could not be confirmed/) });
      expect(checkRepo).toHaveBeenCalledTimes(2);
      expect(fetchMock).not.toHaveBeenCalled();
      expect(own()).toMatchObject([{ tags: { stage: "repo_check", class: "repo_unverified" }, extra: { cause: "installation_null" } }]);
    });

    it("once: the second read decides", async () => {
      checkRepo = vi.fn<() => Promise<ConnectedRepoCheck>>().mockResolvedValueOnce({ verdict: "unverifiable", cause: "timeout" }).mockResolvedValue({ verdict: "current" });
      const p = run();
      await vi.advanceTimersByTimeAsync(2_000);
      expect((await p).error).toBe(false);
    });
  });
});

describe("Stop and the other end events", () => {
  const stop = () => endApprovedPushRuns({ conversationId: WHO.conversationId }, { endedBy: "stop" });

  it.each([
    ["during the repository check", () => void (checkRepo = async () => (stop(), { verdict: "current" }))],
    ["while the pull requests are listed", () => {
      const before = fetchMock.getMockImplementation()!;
      fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
        if (String(url).includes("/pulls")) stop();
        return before(url, init);
      });
    }],
  ])("%s: nothing is opened, the approval is said to be spent, and it is reported", async (_n, arrange) => {
    arrange();
    const r = await run();
    expect(r.error).toBe(true);
    expect(r.text).toMatch(/stopped before anything was sent to GitHub, because the user pressed Stop\. No pull request was opened.*approval .* is spent.*unless the user asks/);
    expect(creates()).toHaveLength(0);
    expect(own()).toEqual([]);
    // The fields of an ended push, and no id.
    expect(aborted()).toMatchObject([{ extra: { path: "handler", ended_by: "stop" } }]);
    expect(JSON.stringify(aborted())).not.toMatch(/user-1|ws-1|conv-1/);
    expect(liveApprovedPushRuns()).toHaveLength(0);
  });

  /** `/pulls` never answers and, like the real `fetch`, rejects when its signal aborts. */
  const hangingList = (then: () => void) => {
    const before = fetchMock.getMockImplementation()!;
    fetchMock.mockImplementation((url: string, init?: RequestInit) => {
      if (!String(url).includes("/pulls")) return before(url, init);
      setTimeout(then, 0);
      return new Promise((_resolve, reject) => init!.signal!.addEventListener("abort", () => reject(init!.signal!.reason)));
    });
  };

  it("ends a list request that is still running at once, and is not reported as a failure of GitHub", async () => {
    hangingList(stop);
    expect((await run()).text).toMatch(/pressed Stop/);
    expect(own()).toEqual([]);
    expect(aborted()).toHaveLength(1);
  });

  it("a server that stops before the request was sent reports no unknown outcome", async () => {
    hangingList(beginApprovedPushShutdown);
    expect((await run()).text).toMatch(/stopped before anything was sent/);
    expect(creates()).toHaveLength(0);
    expect(own()).toEqual([]);
  });

  it("while a new token is requested for the create: nothing is sent", async () => {
    // The token of the list expires within the margin, so the create asks for another one.
    mint = { status: 201, body: { ...((mint as { body: object }).body), expires_at: new Date(Date.now() + 60_000).toISOString() } };
    const before = fetchMock.getMockImplementation()!;
    fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
      if (String(url).includes("/access_tokens") && mints().length === 2) stop();
      return before(url, init);
    });
    expect((await run()).text).toMatch(/pressed Stop/);
    expect(mints()).toHaveLength(2);
    expect(creates()).toHaveLength(0);
  });

  it("a disconnected repository: no advice to ask for another approval here, and the close reason of a session end is kept", async () => {
    checkRepo = async () => (endApprovedPushRuns({ workspaceId: WHO.workspaceId }, { endedBy: "repo_disconnected" }), { verdict: "current" });
    const r = await run();
    expect(r.text).toMatch(/because the repository was disconnected.*Do not ask for another approval in this conversation/);
    expect(r.text).not.toMatch(/needs a new approval/);
    h.reports.length = 0;
    checkRepo = async () => (endApprovedPushRuns({ userId: WHO.userId }, { endedBy: "session_end", closeReason: "idle" }), { verdict: "current" });
    await run();
    expect(aborted()).toMatchObject([{ extra: { ended_by: "session_end", close_reason: "idle" } }]);
  });

  it("once the request is sent nothing cuts it, and its answer counts", async () => {
    const before = fetchMock.getMockImplementation()!;
    let ended = -1;
    fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
      if (init?.method === "POST" && String(url).endsWith("/pulls")) ended = stop();
      return before(url, init);
    });
    expect(JSON.parse((await run()).text)).toMatchObject({ number: 7 });
    expect(ended).toBe(0);
  });

  it.each([
    ["succeeds", { status: 201, body: pr(7) }],
    ["fails", { status: 502 }],
  ] as Array<[string, Reply]>)("a server that stops during the request reports its unknown outcome at once, and not again when it still %s", async (_n, reply) => {
    create = [reply];
    const before = fetchMock.getMockImplementation()!;
    fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
      if (init?.method === "POST" && String(url).endsWith("/pulls")) beginApprovedPushShutdown();
      return before(url, init);
    });
    await run();
    expect(own().map((o) => o.tags)).toEqual([{ stage: "create", class: "shutdown", refused: "none", outcome: "unknown" }]);
  });

  it("a server that stops while the create waits for its token reports the spent approval at once, and once", async () => {
    mint = { status: 201, body: { ...((mint as { body: object }).body), expires_at: new Date(Date.now() + 60_000).toISOString() } };
    const before = fetchMock.getMockImplementation()!;
    let atTheStop = -1;
    fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
      if (String(url).includes("/access_tokens") && mints().length === 2) {
        beginApprovedPushShutdown();
        atTheStop = aborted().length;
      }
      return before(url, init);
    });
    expect((await run()).text).toMatch(/stopped before anything was sent/);
    expect(atTheStop).toBe(1);
    expect(aborted()).toMatchObject([{ extra: { path: "handler", ended_by: "shutdown" } }]);
    expect(own()).toEqual([]);
    expect(creates()).toHaveLength(0);
  });

  it("a server that stops during the lookup after a clear 422 reports the refusal, not an unknown outcome", async () => {
    create = [{ status: 422 }];
    const before = fetchMock.getMockImplementation()!;
    let lists = 0;
    fetchMock.mockImplementation(async (url: string, init?: RequestInit) => {
      if (String(url).includes("/pulls?") && ++lists === 2) beginApprovedPushShutdown();
      return before(url, init);
    });
    await run();
    expect(lists).toBe(2);
    expect(own().map((o) => o.tags)).toEqual([{ stage: "create", class: "http_422", refused: "request", outcome: "not_opened" }]);
  });

  it("a server that is stopping starts none", async () => {
    beginApprovedPushShutdown();
    expect((await run()).text).toMatch(/stopped before anything was sent/);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe("the request", () => {
  it("uses one token for one repository, with the one permission it needs", async () => {
    await run();
    expect(mints()).toHaveLength(1);
    expect(JSON.parse((mints()[0][1] as RequestInit).body as string)).toEqual({
      permissions: { pull_requests: "write" },
      repositories: ["example-repo"],
    });
  });

  it.each([
    ["names another repository", { repositories: [{ full_name: "other/example-repo" }] }],
    ["can write more than was asked for", { permissions: { pull_requests: "write", contents: "write" } }],
  ])("refuses a token that %s", async (_n, wrong) => {
    mint = { status: 201, body: { ...((mint as { body: object }).body), ...wrong } };
    const r = await run();
    expect(r.error).toBe(true);
    expect(r.text).toMatch(/would not give the server access to this repository alone/);
    expect(lists()).toHaveLength(0);
    expect(creates()).toHaveLength(0);
  });

  it("opens the approved pull request, returns its number and address, and leaves one line that says whose it is", async () => {
    const r = await run();
    expect(JSON.parse(r.text)).toEqual({ number: 7, url: "https://github.com/example-org/example-repo/pull/7", alreadyOpen: false });
    expect(JSON.parse((creates()[0][1] as RequestInit).body as string)).toEqual({ head: BRANCH, base: "trunk", title: TITLE, body: ARGS.body });
    const asked = new URL(lists()[0][0] as string);
    expect(Object.fromEntries(asked.searchParams)).toMatchObject({ head: `example-org:${BRANCH}`, base: "trunk", state: "open" });
    for (const [, init] of [...creates(), ...lists()]) expect((init as RequestInit).redirect).toBe("manual");
    expect(h.logs).toContainEqual([{ outcome: "opened", number: 7, ...WHO }, "Web pull request"]);
    expect(h.reports).toEqual([]);
    expect(liveApprovedPushRuns()).toHaveLength(0);
  });

  it("returns the open pull request of the same branch, opens no second one, and says that the approved text was not used", async () => {
    list = [{ status: 200, body: [pr(3)] }];
    const r = await run();
    expect(JSON.parse(r.text)).toMatchObject({ number: 3, alreadyOpen: true, note: expect.stringMatching(/title and description were not applied/) });
    expect(creates()).toHaveLength(0);
  });

  it("finds it whatever the case of the owner and repository", async () => {
    const [connected, answered] = ["Example-Org/Example-Repo", "example-org/EXAMPLE-repo"];
    list = [{ status: 200, body: [pr(3, BRANCH, "trunk", answered)] }];
    const [owner, repo] = connected.split("/");
    const res = await build(granted(), { owner, repo }).handler(ARGS);
    expect(JSON.parse(res.content[0].text)).toMatchObject({ number: 3, alreadyOpen: true });
  });

  it("ignores a listed pull request of another branch, base or repository", async () => {
    list = [{ status: 200, body: [pr(3, "other"), pr(4, BRANCH, "release"), pr(5, BRANCH, "trunk", "example-org/fork"), pr(6, BRANCH, "trunk", null)] }];
    expect(JSON.parse((await run()).text)).toMatchObject({ number: 7, alreadyOpen: false });
  });
});

describe("a failure", () => {
  const tags = (stage: string, cls: string, refused: string, outcome: string) => [{ stage, class: cls, refused, outcome }];

  it.each([
    ["422", { status: 422 }, /no new commits.*not on GitHub.*already open.*default branch was renamed/s, "http_422"],
    ["403", { status: 403 }, /refused the server access.*archived repository/s, "http_403"],
    ["403 for too many requests", { status: 403, body: { message: "API rate limit exceeded" } }, /limiting requests/, "rate_limited"],
    ["429", { status: 429 }, /limiting requests/, "http_429"],
    ["401", { status: 401 }, /refused the server access/, "http_401"],
    ["404", { status: 404 }, /refused the server access/, "http_404"],
    ["307, a renamed repository", { status: 307 }, /renamed or moved/, "http_3xx"],
    ["410", { status: 410 }, /renamed or moved/, "http_4xx"],
  ] as Array<[string, Reply, RegExp, string]>)("GitHub answers %s: its own text, nothing was opened, the approval is spent, one report", async (_n, reply, text, cls) => {
    create = [reply];
    const r = await run();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(text) });
    expect(r.text).toMatch(/No pull request was opened\..*approval .* is spent, although the card still says/);
    expect(r.text).toMatch(/Do not call this tool again unless the user asks/);
    if (/renamed or moved/.test(r.text)) expect(r.text).not.toMatch(/try again in a few minutes/);
    expect(creates()).toHaveLength(1);
    expect(own()).toMatchObject([{ err: null, extra: WHO }]);
    expect(own().map((o) => o.tags)).toEqual(tags("create", cls, "request", "not_opened"));
    // A refused pull request is normal; the rest is an error.
    expect(own()[0].warned).toBe(cls === "http_422" ? true : undefined);
    expect(own()[0].fingerprint).toEqual(["web-pull-request", "open-failed", "create", cls, "request", "not_opened"]);
  });

  it.each([
    [422, /would not give the server access to this repository alone/, "scope_refused"],
    [401, /problem on the server/, "server_key_refused"],
    [404, /refused the server access/, "http_404"],
  ])("the token request is refused with %i: a cause of its own, told apart from a refused pull request", async (status, text, cls) => {
    mint = { status };
    const r = await run();
    expect(r.text).toMatch(text);
    expect(r.text).toMatch(/No pull request was opened/);
    expect(own().map((o) => o.tags)).toEqual(tags("list", cls, "token", "not_opened"));
  });

  it.each([
    ["a 502", { status: 502 }, "http_5xx"],
    ["a 408", { status: 408 }, "http_408"],
    ["a lost connection", new TypeError("fetch failed"), "network"],
    ["an answer without a number", { status: 201, body: {} }, "bad_shape"],
    ["an accepted request with an unreadable answer", { status: 201, raw: "<html>" }, "other"],
  ] as Array<[string, Reply, string]>)("%s after the request was sent: sent once, then looked up", async (_n, reply, cls) => {
    create = [reply];
    list = [{ status: 200, body: [] }, { status: 200, body: [pr(9)] }];
    expect(JSON.parse((await run()).text)).toMatchObject({ number: 9, alreadyOpen: false, note: expect.stringMatching(/no clear answer/) });
    expect(creates()).toHaveLength(1);
    expect(own().map((o) => o.tags)).toEqual(tags("create", cls, "request", "found_open"));

    // The same without a pull request in the second list: neither opened nor not opened.
    h.reports.length = 0;
    list = [{ status: 200, body: [] }];
    const r = await run();
    expect(r.error).toBe(true);
    expect(r.text).toMatch(/may or may not have been opened/);
    expect(r.text).not.toMatch(/No pull request was opened/);
    expect(own().map((o) => o.tags)).toEqual(tags("create", cls, "request", "unknown"));
  });

  it("a 422 because the pull request was opened since the first list: its link, as already open", async () => {
    create = [{ status: 422 }];
    list = [{ status: 200, body: [] }, { status: 200, body: [pr(9)] }];
    expect(JSON.parse((await run()).text)).toMatchObject({ number: 9, alreadyOpen: true, note: expect.stringMatching(/not applied/) });
    expect(own().map((o) => o.tags)).toEqual(tags("create", "http_422", "request", "found_open"));
    expect(own()[0].warned).toBe(true);
  });

  it("a 422 whose lookup fails is still a refusal: nothing was opened by this call", async () => {
    create = [{ status: 422 }];
    list = [{ status: 200, body: [] }, { status: 502 }];
    expect((await run()).text).toMatch(/No pull request was opened/);
    expect(own()).toMatchObject([{ tags: { class: "http_422", outcome: "not_opened" }, extra: { lookup: "http_5xx" } }]);
  });

  it("GitHub is down for the request and for the lookup: still unknown, in one report", async () => {
    create = [{ status: 502 }];
    list = [{ status: 200, body: [] }, { status: 502 }];
    const r = await run();
    expect(r.text).toMatch(/may or may not have been opened/);
    expect(r.text).not.toMatch(/No pull request was opened/);
    expect(creates()).toHaveLength(1);
    expect(own()).toMatchObject([{ tags: { outcome: "unknown" }, extra: { lookup: "http_5xx" } }]);
  });

  it.each([
    ["cannot be read", { status: 500 }, "http_5xx"],
    ["is not a list", { status: 200, body: { message: "x" } }, "bad_shape"],
    ["is refused with a 422", { status: 422 }, "http_422"],
  ] as Array<[string, Reply, string]>)("the list %s: nothing is opened, because a second pull request could be the result", async (_n, reply, cls) => {
    list = [reply];
    const r = await run();
    expect(r.text).toMatch(/could not be reached or did not answer as expected.*No pull request was opened/s);
    expect(creates()).toHaveLength(0);
    expect(own().map((o) => o.tags)).toEqual(tags("list", cls, "request", "not_opened"));
    expect(own()[0].warned).toBeUndefined(); // an error, a 422 too: it is about our query
  });

  it.each([
    ["a 403", { status: 403 }], ["a 422", { status: 422 }], ["a 502", { status: 502 }], ["a network error", new TypeError(`fetch failed ${BRANCH}`)],
  ] as Array<[string, Reply]>)("%s on either request puts no branch, title or GitHub text in a log line, an event or the answer", async (_n, reply) => {
    for (const where of ["list", "create"] as const) {
      h.logs.length = 0;
      h.reports.length = 0;
      list = where === "list" ? [reply] : [{ status: 200, body: [] }];
      create = [reply];
      const r = await run();
      const sinks = JSON.stringify([h.logs, h.reports], (_k, v) => (v instanceof Error ? `${v.name} ${v.message}` : v));
      expect(h.reports.length).toBeGreaterThan(0);
      for (const planted of ["planted", encodeURIComponent(BRANCH)]) {
        expect(sinks).not.toContain(planted);
        expect(r.text).not.toContain(planted);
      }
    }
  });
});
