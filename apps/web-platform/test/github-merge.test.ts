/**
 * #14893 Phase 3: the merge tool of web conversations, on the real `github-api.ts` and `github-app.ts` over a fake GitHub, so what is
 * asserted is what would reach GitHub, the card, the log and Sentry.
 *
 * Held here: nothing is merged without a grant the gate wrote; GitHub is asked everything again first, and any change spends the
 * approval without a merge; the merge is asked for once, with the approved commit; the commit text is the server's own (CLO K4); and a
 * call without a clear answer is never repeated and never called a success or a failure.
 */
import { generateKeyPairSync } from "node:crypto";
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ logs: [] as unknown[][], reports: [] as unknown[][], delays: [] as number[], onDelay: undefined as (() => void) | undefined }));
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
vi.mock("@/server/github-retry", async (orig) => ({
  ...(await orig<typeof import("@/server/github-retry")>()),
  delay: async (ms: number) => void (h.delays.push(ms), await null, h.onDelay?.()),
}));
vi.mock("@/server/github/customer-bindings", async (orig) => ({
  ...(await orig<typeof import("@/server/github/customer-bindings")>()),
  assertCustomerInstallationBound: vi.fn(async () => {}),
}));

import { z } from "zod/v4";
import { handlerArgsKey } from "@/server/approval/canonical";
import { ExecutionGrants, putGrant, type ExecutionBinding } from "@/server/approval/grants";
import { MERGE_PULL_REQUEST_TOOL } from "@/server/approval/tools";
import { __resetApprovedPushRunsForTests, beginApprovedPushShutdown, endApprovedPushRuns, liveApprovedPushRuns } from "@/server/approved-push-runs";
import type { ConnectedRepoCheck } from "@/server/connected-repo-revalidate";
import { buildWebMergeTool, MERGE_REREAD_MS, mergeCommitText } from "@/server/github-merge";
import { BASE, cleanWorld, fakeGithub, HEAD, OTHER, REPO_ID, run as checkRun, type Answer, type World } from "./helpers/fake-merge-github";

const ARGS = { pull_number: 7, method: "squash" };
const WHO = { userId: "user-1", workspaceId: "ws-1", conversationId: "conv-1" };
const APPROVAL = "00000000-0000-4000-8000-000000000006";
const APPROVED: NonNullable<ExecutionBinding["merge"]> = { approvalId: APPROVAL, repoId: REPO_ID, headSha: HEAD, baseSha: BASE, checks: { state: "passed", total: 2, passed: 2 } };

let world: World;
let installation = 81_000;
let members: () => Promise<number>;
let checkRepo: () => Promise<ConnectedRepoCheck>;
let results: unknown[][];
/** Called when a request reaches GitHub, before it is answered. */
let onRequest: (method: string, path: string) => void;
const github = fakeGithub(() => world);
const originalFetch = globalThis.fetch;
globalThis.fetch = (async (url: string, init?: RequestInit) => {
  onRequest(init?.method ?? "GET", new URL(url).pathname);
  return github.fetch(url, init);
}) as typeof fetch;
afterAll(() => {
  globalThis.fetch = originalFetch;
});
beforeEach(() => {
  installation += 1;
  world = cleanWorld();
  members = async () => 1;
  checkRepo = async () => ({ verdict: "current" });
  results = [];
  onRequest = () => undefined;
  h.onDelay = undefined;
  h.logs.length = h.reports.length = h.delays.length = 0;
  github.reset();
  __resetApprovedPushRunsForTests();
});

type Tool = { name: string; description: string; schema: z.ZodRawShape; handler: (a: Record<string, unknown>) => Promise<{ isError?: true; content: Array<{ text: string }> }> };
const build = (grants: ExecutionGrants) =>
  buildWebMergeTool({
    installationId: installation, owner: "example-org", repo: "example-repo", defaultBranch: "trunk", grants, ...WHO,
    checkRepo: () => checkRepo(), countMembers: () => members(), onResult: (...a) => void results.push(a),
  }) as unknown as Tool;
/** The grant the gate writes for this call. */
const granted = (args: Record<string, unknown> = ARGS, merge: ExecutionBinding["merge"] = APPROVED) => {
  const g = new ExecutionGrants();
  g.enforcing = true;
  putGrant(g, MERGE_PULL_REQUEST_TOOL, args, { workspaceId: "ws", headSha: HEAD, merge });
  return g;
};
const call = async (args: Record<string, unknown> = ARGS, grants = granted(args)) => {
  const r = await build(grants).handler(args);
  return { error: r.isError === true, text: r.content[0].text };
};
const puts = () => github.sent.filter((s) => s.method !== "GET" && s.path !== "/graphql");
const own = () => h.reports.map(([err, o]) => ({ err, ...(o as { feature: string; op: string; tags?: unknown; extra?: unknown; fingerprint?: string[]; warned?: true }) })).filter((o) => o.feature === "web-merge");
const aborted = () => h.reports.map(([, o]) => o as { op: string; extra: unknown }).filter((o) => o.op === "approval-consumed-aborted");

describe("the tool", () => {
  it("has the approval name, and the same key for the gate and the handler", () => {
    const t = build(new ExecutionGrants());
    expect(`mcp__soleur_platform__${t.name}`).toBe(MERGE_PULL_REQUEST_TOOL);
    expect(handlerArgsKey(MERGE_PULL_REQUEST_TOOL, z.object(t.schema).parse(ARGS))).toBe(handlerArgsKey(MERGE_PULL_REQUEST_TOOL, ARGS));
    expect(t.description).toContain("trunk");
    // The agent cannot see the card, so it is told what the card leaves out.
    expect(t.description).toMatch(/does not show the title, the description, or the names of files or checks/);
  });

  it("takes a number and one of two methods, and no text", () => {
    const schema = z.strictObject(build(new ExecutionGrants()).schema);
    expect(Object.keys(schema.shape)).toEqual(["pull_number", "method"]);
    for (const bad of [{ ...ARGS, method: "rebase" }, { ...ARGS, pull_number: 0 }, { ...ARGS, pull_number: 1.5 }, { pull_number: 7 }]) expect(schema.safeParse(bad).success).toBe(false);
  });
});

describe("the merge", () => {
  it("is one call, with the approved commit, the method and the server's own text, and a token for this repository and two permissions", async () => {
    const r = await call();
    expect(r.error).toBe(false);
    expect(r.text).toMatch(/^Pull request #7 is merged into trunk\. GitHub confirmed it\./);
    expect(r.text).toContain("https://github.com/example-org/example-repo/pull/7");
    expect(puts()).toEqual([
      {
        method: "PUT", path: "/repos/example-org/example-repo/pulls/7/merge", redirect: "manual",
        permissions: { contents: "write", pull_requests: "write" },
        // The whole body: nothing of the agent, the pull request or a person, and GitHub's own default text is not used (CLO K4).
        body: {
          sha: HEAD, merge_method: "squash",
          commit_title: "Merge pull request #7, approved in Soleur",
          commit_message: `An Owner of the Soleur workspace approved this merge.\n\nSoleur-Approval: ${APPROVAL}`,
        },
      },
    ]);
    // For the agent: what was done, and the commit to undo.
    expect(r.text).toMatch(new RegExp(`Note for the agent.*It was .*squash.*the new commit on trunk is ${OTHER}\\.`));
    expect(github.mints).toContainEqual({ repositories: ["example-repo"], permissions: { contents: "write", pull_requests: "write" } });
    expect(results).toEqual([[APPROVAL, "merged"]]);
    expect(own()).toEqual([]);
    expect(h.logs).toContainEqual([{ outcome: "merged", number: 7, ...WHO }, "Web merge"]);
    expect(liveApprovedPushRuns()).toHaveLength(0);
  });

  it("a merge commit is asked for as such", async () => {
    await call({ ...ARGS, method: "merge" });
    expect(puts()[0].body).toMatchObject({ merge_method: "merge", sha: HEAD });
  });

  it("the commit text takes the number and the approval's id only", () => {
    expect(mergeCommitText(218, APPROVAL)).toEqual({
      commit_title: "Merge pull request #218, approved in Soleur",
      commit_message: `An Owner of the Soleur workspace approved this merge.\n\nSoleur-Approval: ${APPROVAL}`,
    });
  });

  it("no name of a check, commit, file or person reaches the log, a report or the card", async () => {
    world.checkRuns = [checkRun("planted-check", "failure")];
    await call();
    world = cleanWorld();
    world.merge = { status: 405 };
    await call();
    expect(JSON.stringify([h.logs, h.reports, results])).not.toMatch(/planted|billing/);
  });
});

describe("nothing is merged", () => {
  it.each([
    ["the gate never ran in this session", () => new ExecutionGrants()],
    ["the grant is for another pull request", () => granted({ ...ARGS, pull_number: 8 })],
    ["the grant is for another method", () => granted({ ...ARGS, method: "merge" })],
    ["the grant says nothing about a merge", () => granted(ARGS, undefined as never)],
  ])("without a grant: %s", async (_n, grants) => {
    const g = grants();
    if (_n.includes("says nothing")) putGrant(g, MERGE_PULL_REQUEST_TOOL, ARGS, { workspaceId: "ws" });
    const r = await call(ARGS, g);
    expect(r.error).toBe(true);
    expect(JSON.parse(r.text)).toMatchObject({ code: "approval_grant_missing", error: expect.stringMatching(/this call merged nothing/) });
    expect(github.sent).toEqual([]);
    expect(h.reports).toHaveLength(1);
  });

  it("for a second identical call: one approval, one merge", async () => {
    const g = granted();
    expect((await call(ARGS, g)).error).toBe(false);
    expect((await call(ARGS, g)).error).toBe(true);
    expect(puts()).toHaveLength(1);
  });

  const moved = () => void ((world.pull.headRefOid = OTHER), (world.commit.oid = OTHER));
  it.each([
    ["the pull request changed", moved, /You approved version aaaaaaa of pull request #7, but the pull request has changed since/],
    ["the default branch moved", () => void (world.pull.baseRef = { target: { oid: OTHER } }), /trunk has changed since the card was made/],
    ["the checks are gone", () => void ((world.checkRuns = []), (world.commit.statusCheckRollup = null)), /no longer what the card showed/],
    ["a check fails now", () => void (world.checkRuns = [checkRun("build", "failure")]), /did not pass: build/],
    ["the state is not clean any more", () => void (world.pull.mergeStateStatus = "BLOCKED"), /GitHub is blocking the merge/],
    ["a queue was switched on", () => void (world.repository.mergeQueue = { id: "x" }), /merge queue/],
    ["a second member joined", () => void (members = async () => 2), /workspace with one member/],
    ["another repository has the name", () => void (world.repository.databaseId = 1), /repository connected to this workspace has changed/],
    ["the connected repository changed", () => void (checkRepo = async () => ({ verdict: "changed" })), /repository connected to this workspace has changed/],
  ])("%s since the approval: the approval is spent, and the text says so", async (_n, change, text) => {
    change();
    const r = await call();
    expect(r.error).toBe(true);
    expect(r.text).toMatch(text);
    expect(r.text).toMatch(/Nothing was merged/);
    expect(r.text).toMatch(/approval can't be used again/);
    expect(r.text).toMatch(/The approval is spent\. Another try needs a new approval\./);
    // The card was already shown, so the text does not speak of asking for an approval.
    expect(r.text).not.toMatch(/I can't ask you to approve|merge card/);
    expect(puts()).toEqual([]);
    expect(results).toEqual([[APPROVAL, "not_merged_soleur"]]);
    // Normal, so it is logged and not reported.
    expect(own()).toEqual([]);
  });

  it.each([
    ["GitHub gives no answer", () => void (world.instead["graphql:MergeState"] = { status: 502 }), "recheck", "github_unreachable:http_502"],
    ["the rules cannot be read", () => void (world.instead["GET /branches/trunk/protection"] = { status: 403 }), "recheck", "rules_unreadable:http_403"],
    ["the members cannot be counted", () => void (members = async () => Promise.reject(new Error("db"))), "recheck", expect.stringMatching(/^members_unreadable:/)],
  ])("%s: refused and reported as a fault", async (_n, arrange, stage, cause) => {
    arrange();
    const r = await call();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(/Nothing was merged/) });
    expect(puts()).toEqual([]);
    expect(own()).toMatchObject([{ err: null, tags: { stage, cause, outcome: "not_merged" }, extra: WHO }]);
    expect(results).toEqual([[APPROVAL, "not_merged_soleur"]]);
  });

  it.each([
    ["for what was asked, which the user can change", { status: 422 }, "permission_missing", "mint_422", false],
    ["by a server error", { status: 500 }, "github_unreachable", "mint_500", true],
  ])("only the merge's own token is refused, %s: nothing is merged, and the cause is named", async (_n, reply, code, cause, fault) => {
    onRequest = (method, path) => {
      if (method === "GET" && path.endsWith("/check-runs")) world.instead["mint:contents"] = reply;
    };
    const r = await call();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(/Nothing was merged/) });
    expect(puts()).toEqual([]);
    if (fault) expect(own()).toMatchObject([{ err: null, tags: { stage: "merge", cause: `${code}:${cause}`, outcome: "not_merged" } }]);
    else {
      expect(own()).toEqual([]);
      expect(h.logs).toContainEqual([{ outcome: "not_ready", stage: "merge", codes: [code], cause, number: 7, ...WHO }, "Web merge"]);
    }
  });

  it("the connected repository cannot be read: said as such, and not as a stop", async () => {
    checkRepo = async () => ({ verdict: "indeterminate", code: "db" }) as never;
    const r = await call();
    expect(r.text).toMatch(/could not check which repository is connected to this workspace\. Nothing was merged/);
    expect(results).toEqual([[APPROVAL, "not_merged_soleur"]]);
    expect(puts()).toEqual([]);
  });

  it("already merged: said as such, and no new approval is asked for", async () => {
    world.pull.state = "MERGED";
    const r = await call();
    expect(r.text).toMatch(/was already merged when Soleur checked GitHub again\. This request merged nothing/);
    expect(r.text).not.toMatch(/needs a new approval/);
    expect(puts()).toEqual([]);
    expect(results).toEqual([[APPROVAL, "already_merged"]]);
  });
});

describe("GitHub's answer to the merge", () => {
  it.each([405, 409, 403, 404, 422, 301])("%i is final: not merged, one call, no second look", async (status) => {
    world.merge = { status };
    const r = await call();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(/^You approved it, but GitHub did not merge it\./) });
    expect(puts()).toHaveLength(1);
    expect(h.delays).toEqual([]);
    expect(results).toEqual([[APPROVAL, "not_merged_github"]]);
    expect(own()).toMatchObject([{ tags: { stage: "merge", cause: `http_${status}`, outcome: "not_merged" } }]);
    // A merge that GitHub refuses is normal for two statuses; any other is for someone to look at.
    expect(own()[0].warned).toBe(status === 405 || status === 409 ? true : undefined);
  });

  it("an unclear answer is read again only after the wait", async () => {
    world.merge = { status: 502 };
    h.onDelay = () => void (world.merged = true);
    expect((await call()).text).toMatch(/GitHub confirmed it/);
  });

  it("merged meanwhile, but at another version: that was not this merge", async () => {
    world.merge = { status: 502 };
    world.merged = true;
    h.onDelay = () => void (world.pull.headRefOid = OTHER);
    expect((await call()).text).toMatch(/can't tell yet/);
    expect(results).toEqual([[APPROVAL, "unknown"]]);
  });

  const unclear: Array<[string, Answer, unknown]> = [
    ["a 502", { status: 502 }, "http_502"],
    ["a 408", { status: 408 }, "http_408"],
    ["a lost connection", new TypeError("fetch failed"), expect.any(String)],
    ["an answer that does not say `merged`", { status: 200, body: {} }, "bad_shape"],
    ["an unreadable answer", { status: 200, raw: "<html>" }, expect.any(String)],
  ];
  it.each(unclear)("%s: asked once, read again after the wait, and merged when GitHub says so", async (_n, answer, cause) => {
    world.merge = answer;
    world.merged = true;
    const r = await call();
    expect(r).toMatchObject({ error: false, text: expect.stringMatching(/GitHub confirmed it/) });
    expect(puts()).toHaveLength(1);
    expect(h.delays).toEqual([MERGE_REREAD_MS]);
    expect(results).toEqual([[APPROVAL, "merged"]]);
    expect(own()).toMatchObject([{ tags: { stage: "merge", cause, outcome: "merged" }, warned: true }]);
  });

  it.each(unclear)("%s, and the second look does not show a merge: neither merged nor not merged", async (_n, answer, cause) => {
    world.merge = answer;
    const r = await call();
    expect(r.error).toBe(true);
    expect(r.text).toMatch(/^Soleur can't tell yet whether pull request #7 was merged/);
    expect(r.text).not.toMatch(/Nothing was merged|GitHub confirmed|needs a new approval/);
    expect(puts()).toHaveLength(1);
    expect(results).toEqual([[APPROVAL, "unknown"]]);
    expect(own()).toMatchObject([{ tags: { stage: "merge", cause, outcome: "unknown" } }]);
    expect(own()[0].warned).toBeUndefined();
  });

  it.each([{ status: 502 }, { status: 200, body: {} }])("the second look fails too (%j): unknown, in one report that names both", async (reread) => {
    world.merge = { status: 502 };
    world.instead["GET /pulls/7"] = reread;
    onRequest = (method) => {
      // The files and commits of the pull request share the path, and are not read on the second look.
      if (method === "PUT") world.instead["GET /pulls/7"] = reread;
    };
    expect((await call()).text).toMatch(/can't tell yet/);
    expect(own()).toMatchObject([{ tags: { cause: expect.stringMatching(/^http_502:reread_/), outcome: "unknown" } }]);
    expect(puts()).toHaveLength(1);
  });
});

describe("Stop and the other end events", () => {
  const stop = () => endApprovedPushRuns({ conversationId: WHO.conversationId }, { endedBy: "stop" });

  it.each([
    ["during the repository check", () => void (checkRepo = async () => (stop(), { verdict: "current" }))],
    ["while GitHub is asked again", () => void (onRequest = (_m, path) => path.endsWith("/check-runs") && void stop())],
    ["while the token for the merge is requested", () => void (onRequest = (_m, path) => path.endsWith("/access_tokens") && github.mints.length === 2 && void stop())],
  ])("%s: nothing is merged, the approval is spent, and it is reported without ids", async (_n, arrange) => {
    arrange();
    const r = await call();
    expect(r).toMatchObject({ error: true, text: expect.stringMatching(/it was stopped before it started\. Nothing was merged/) });
    expect(puts()).toEqual([]);
    expect(results).toEqual([[APPROVAL, "stopped"]]);
    expect(own()).toEqual([]);
    expect(aborted()).toMatchObject([{ extra: { path: "handler", ended_by: "stop" } }]);
    expect(JSON.stringify(aborted())).not.toMatch(/user-1|ws-1|conv-1/);
    expect(liveApprovedPushRuns()).toHaveLength(0);
  });

  it("once the merge is sent nothing ends it, and its answer counts", async () => {
    let ended = -1;
    onRequest = (method) => void (method === "PUT" && (ended = stop()));
    expect((await call()).error).toBe(false);
    expect(ended).toBe(0);
  });

  it.each([
    ["succeeds", { status: 200, body: { merged: true } }, "merged"],
    ["fails", { status: 502 }, "unknown"],
  ] as Array<[string, Answer, string]>)("a server that stops during the merge reports it as unknown at once, and not again when it still %s", async (_n, answer, last) => {
    world.merge = answer;
    onRequest = (method) => void (method === "PUT" && beginApprovedPushShutdown());
    await call();
    expect(own().map((o) => o.tags)).toEqual([{ stage: "merge", cause: "shutdown", outcome: "unknown" }]);
    expect(results).toEqual([[APPROVAL, "unknown"], [APPROVAL, last]]);
  });

  it("a server that stops while the merge waits for its token reports the spent approval at once, and once", async () => {
    let atTheStop = -1;
    onRequest = (_m, path) => {
      if (!path.endsWith("/access_tokens") || github.mints.length !== 2) return;
      beginApprovedPushShutdown();
      atTheStop = aborted().length;
    };
    expect((await call()).text).toMatch(/stopped before it started/);
    expect(atTheStop).toBe(1);
    expect(aborted()).toMatchObject([{ extra: { path: "handler", ended_by: "shutdown" } }]);
    expect(results).toEqual([[APPROVAL, "stopped"]]);
    expect(own()).toEqual([]);
    expect(puts()).toEqual([]);
  });

  it("the repository was disconnected: the text says that, since asking again cannot help", async () => {
    checkRepo = async () => (endApprovedPushRuns({ conversationId: WHO.conversationId }, { endedBy: "repo_disconnected" }), { verdict: "current" });
    expect((await call()).text).toMatch(/repository connected to this workspace has changed/);
    expect(puts()).toEqual([]);
  });

  it("a server that is stopping starts none", async () => {
    beginApprovedPushShutdown();
    expect((await call()).text).toMatch(/stopped before it started/);
    expect(github.sent).toEqual([]);
  });
});
