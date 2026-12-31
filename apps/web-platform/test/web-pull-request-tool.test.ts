/**
 * #14893 Phase 2: the pull request tool of web conversations (flag `merge-tool`), on the real `github-api.ts` and `github-app.ts`
 * over a fake `fetch`, so what is asserted is what would reach GitHub, the log and Sentry.
 *
 * Held here: nothing is sent without a grant written by the gate, against another base, or after the connected repository changed;
 * the token names one repository and one permission; an open pull request of the same branch is returned instead of a second one; a
 * request with an unknown outcome is never sent twice; and no branch name, title or text of GitHub reaches a log line or an event.
 */
import { generateKeyPairSync } from "node:crypto";
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";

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
  return { reportSilentFallback: rec, warnSilentFallback: rec, infoSilentFallback: rec, mirrorWarnWithDebounce: rec };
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
import { buildWebPullRequestTool } from "@/server/web-pull-request-tool";

const BRANCH = "feat/planted-branch-name";
const TITLE = "planted title text";
const ARGS = { head: BRANCH, base: "trunk", title: TITLE, body: "planted body text" };
const SAID = "planted words of GitHub";

type Reply = { status: number; body?: unknown } | Error;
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

const pr = (number: number, ref = BRANCH, base = "trunk") => ({ number, head: { ref }, base: { ref: base }, html_url: "https://evil.example/x" });
const respond = (r: Reply): Response => {
  if (r instanceof Error) throw r;
  return new Response(JSON.stringify(r.body ?? { message: `${SAID} ${BRANCH}` }), { status: r.status });
};
const sent = (method: string, part: string) =>
  fetchMock.mock.calls.filter(([url, init]) => String(url).includes(part) && ((init as RequestInit | undefined)?.method ?? "GET") === method);
const creates = () => sent("POST", "/pulls");
const lists = () => sent("GET", "/pulls");
const mints = () => sent("POST", "/access_tokens");

beforeEach(() => {
  installation += 1;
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
const build = (grants: ExecutionGrants) =>
  buildWebPullRequestTool({
    installationId: installation, owner: "example-org", repo: "example-repo", defaultBranch: "trunk", grants, checkRepo: () => checkRepo(),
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
    ["the approval flow never ran in this session", () => new ExecutionGrants()],
    ["the flow ran and wrote no grant for this call", () => granted({ ...ARGS, title: "another title" })],
  ])("without a grant: %s", async (_n, grants) => {
    const r = await run(ARGS, grants());
    expect(r.error).toBe(true);
    expect(JSON.parse(r.text).code).toBe("approval_grant_missing");
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("for a second identical call: one approval opens one pull request", async () => {
    const g = granted();
    expect((await run(ARGS, g)).error).toBe(false);
    expect((await run(ARGS, g)).error).toBe(true);
    expect(creates()).toHaveLength(1);
  });

  it.each([
    ["another base", { ...ARGS, base: "release" }],
    ["the default branch as head", { ...ARGS, head: "trunk" }],
    ["a head of another repository", { ...ARGS, head: "someone:feat" }],
  ])("with a grant but %s", async (_n, args) => {
    const r = await run(args);
    expect(r.error).toBe(true);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it.each([
    [{ verdict: "changed" }, /repository connected to this workspace changed/],
    [{ verdict: "unverifiable", cause: "timeout" }, /could not be confirmed/],
  ] as Array<[ConnectedRepoCheck, RegExp]>)("when the repository check says %j", async (verdict, text) => {
    checkRepo = async () => verdict;
    const r = await run();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(text) });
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

  it("refuses a token that names another repository", async () => {
    mint = { status: 201, body: { ...((mint as { body: object }).body), repositories: [{ full_name: "other/example-repo" }] } };
    expect((await run()).error).toBe(true);
    expect(lists()).toHaveLength(0);
    expect(creates()).toHaveLength(0);
  });

  it("opens the approved pull request and returns its number and address", async () => {
    const r = await run();
    expect(JSON.parse(r.text)).toEqual({ number: 7, url: "https://github.com/example-org/example-repo/pull/7", alreadyOpen: false });
    expect(JSON.parse((creates()[0][1] as RequestInit).body as string)).toEqual({ head: BRANCH, base: "trunk", title: TITLE, body: ARGS.body });
    const asked = new URL(lists()[0][0] as string);
    expect(Object.fromEntries(asked.searchParams)).toMatchObject({ head: `example-org:${BRANCH}`, base: "trunk", state: "open" });
  });

  it("returns the open pull request of the same branch and opens no second one", async () => {
    list = [{ status: 200, body: [pr(3)] }];
    const r = await run();
    expect(JSON.parse(r.text)).toMatchObject({ number: 3, alreadyOpen: true });
    expect(creates()).toHaveLength(0);
  });

  it("ignores a listed pull request of another branch or base", async () => {
    list = [{ status: 200, body: [pr(3, "other"), pr(4, BRANCH, "release")] }];
    expect(JSON.parse((await run()).text)).toMatchObject({ number: 7, alreadyOpen: false });
  });
});

describe("a failure", () => {
  it.each([
    [422, /no new commits.*not on GitHub/s],
    [403, /did not accept/],
    [404, /did not accept/],
  ])("GitHub answers %i: its own text, nothing was opened, and the approval is spent", async (status, text) => {
    create = [{ status }];
    const r = await run();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(text) });
    expect(r.text).toMatch(/No pull request was opened/);
    expect(r.text).toMatch(/approval .* is spent/);
    expect(creates()).toHaveLength(1);
  });

  it("the token is refused with 422: the app does not cover the repository", async () => {
    mint = { status: 422 };
    const r = await run();
    expect(r.text).toMatch(/access to this repository/);
    expect(r.text).toMatch(/No pull request was opened/);
  });

  it.each([
    ["a 502", { status: 502 } as Reply],
    ["a lost connection", new TypeError("fetch failed") as Reply],
    ["an answer without a number", { status: 201, body: {} } as Reply],
  ])("%s after the request was sent: sent once, then looked up", async (_n, reply) => {
    create = [reply];
    list = [{ status: 200, body: [] }, { status: 200, body: [pr(9)] }];
    expect(JSON.parse((await run()).text)).toMatchObject({ number: 9 });
    expect(creates()).toHaveLength(1);
  });

  it("an unknown outcome that the lookup does not settle is said as one", async () => {
    create = [{ status: 502 }];
    const r = await run();
    expect(r.error).toBe(true);
    expect(r.text).toMatch(/may or may not have been opened/);
    expect(r.text).not.toMatch(/No pull request was opened/);
    expect(creates()).toHaveLength(1);
  });

  it("the list cannot be read: nothing is opened, because a second pull request could be the result", async () => {
    list = [{ status: 500 }];
    const r = await run();
    expect(r.text).toMatch(/No pull request was opened/);
    expect(creates()).toHaveLength(0);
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
