import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import path from "node:path";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { ONE_RUN, rewrite, run, TARGETS } from "../infra/egress-chain/graphql-reach.mjs";

// The token-reach script of #14892 against a local stub: what each answer of GitHub means, and that no answer is printed.

type Request = { query: string; variables: Record<string, unknown> };
type Reply = { status?: number; location?: string; hangUp?: boolean; body: unknown };
type Capture = { command: string; requests: Request[] };

const SCRIPT = path.join(__dirname, "../infra/egress-chain/graphql-reach.mjs");
const FIXTURE = path.join(__dirname, "fixtures/gh-2.108.0-queries.json");
// Planted in every answer, and never allowed in the output.
const PRIVATE = "planted-private-name";
const TOKEN = "stub-token";
const targets: Record<string, unknown> = { linkedIssue: 901, privateIssue: 902, privateIssueNodeId: "synthetic-node-id", statusPull: 904 };

const fixture = JSON.parse(readFileSync(FIXTURE, "utf8")) as { captures: Record<string, Capture>; jsonFields: Record<string, unknown> };
// Enough for a row of the table: every row runs every check. The first test sends all captures.
const FEW = ["issue-list", "issue-view-number", "pr-checks-number", "pr-view-many", "repo-view"];
const few = Object.fromEntries(FEW.map((name) => [name, fixture.captures[name]]));

let server: ReturnType<typeof createServer>;
let url = "";
let reply: (request: Request) => Reply;
let requests: Request[] = [];

beforeAll(async () => {
  server = createServer(async (req, res) => {
    let text = "";
    for await (const chunk of req) text += chunk;
    const request = JSON.parse(text) as Request;
    requests.push(request);
    if (req.headers.authorization !== `Bearer ${TOKEN}` || req.headers["graphql-features"] !== "merge_queue") return void res.writeHead(400).end();
    const { status = 200, location, hangUp, body } = reply(request);
    if (hangUp) return void req.socket.destroy();
    res.statusCode = status;
    if (location) res.setHeader("location", location);
    res.end(typeof body === "string" ? body : JSON.stringify(body));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
afterAll(() => new Promise((resolve) => server.close(resolve)));

const error = (type: string | undefined, extra = {}) => ({ type, message: `Could not resolve ${PRIVATE}`, ...extra });
const denied = (data: unknown = null, type = "NOT_FOUND") => ({ body: { data, errors: [error(type)] } });
const ok = (data: unknown) => ({ body: { data } });
const item = { id: PRIVATE, number: 1, title: PRIVATE, url: `https://github.com/${PRIVATE}`, repository: { nameWithOwner: PRIVATE } };
const page = { pageInfo: { hasNextPage: false, endCursor: "cursor" }, nodes: [item] };
const hiddenLinks = {
  parent: null,
  subIssues: { nodes: [], totalCount: 0 },
  subIssuesSummary: { total: 0 },
  blockedBy: { nodes: [], totalCount: 0 },
  blocking: { nodes: [], totalCount: 0 },
};
const linkedIssue = (links = {}) => ({ repository: { issue: { title: PRIVATE, ...hiddenLinks, ...links } } });
const contexts = (typename: string, hasNextPage = false) => {
  const rollup = { contexts: { nodes: [{ __typename: typename, name: PRIVATE }], pageInfo: { hasNextPage, endCursor: "c" } } };
  return { node: { statusCheckRollup: { nodes: [{ commit: { statusCheckRollup: rollup } }] } } };
};

// Which question a request asks. A test replaces the answer to one of them.
const QUESTIONS: Record<string, (request: Request) => boolean> = {
  ownControl: ({ query }) => query.includes('name: "soleur", followRenames: false) { id }'),
  publicControl: ({ query }) => query.includes('owner: "cli"'),
  privateRepository: ({ query }) => query.includes('name: "operator-digest"'),
  privateResource: ({ query }) => query.includes('/operator-digest")'),
  privateIssue: ({ query }) => query.includes("/operator-digest/issues/902"),
  privateNode: ({ query }) => query.includes('node(id: "synthetic-node-id")'),
  linked: ({ variables }) => variables.number === 901,
  ownerRepositories: ({ query }) => query.includes("privacy: PRIVATE"),
  twoFactor: ({ query }) => query.includes("requiresTwoFactorAuthentication"),
  ipAllowList: ({ query }) => query.includes("ipAllowListEnabledSetting"),
  movedTarget: ({ query }) => query.includes("vscode-jupyter"),
  movedIssue: ({ query }) => query.includes("issue(number: 15083)"),
  movedEither: ({ query }) => query.includes("issueOrPullRequest(number: 15083)"),
  movedResource: ({ query }) => query.includes("vscode-python/issues/15083"),
  movedRepository: ({ query }) => query.includes('name: "vscode-python"'),
  statuses: ({ query }) => query.includes("/pull/904"),
  oldNameResource: ({ query }) => query.includes("vue-next/issues/1"),
  newNameResource: ({ query }) => query.includes("vuejs/core/issues/1"),
  oldNameFollowed: ({ query }) => query.includes('name: "vue-next", followRenames: true'),
  shapeIssueList: ({ query }) => query.includes("query IssueList"),
  shapeComments: ({ query }) => query.includes("query CommentsForPullRequest"),
  other: () => true,
};
type Answers = Partial<Record<string, Reply>>;
const GOOD: Answers = {
  privateRepository: denied({ repository: null }),
  privateResource: ok({ resource: null }),
  privateIssue: ok({ resource: null }),
  privateNode: denied({ node: null }),
  linked: ok(linkedIssue()),
  ownerRepositories: ok({ repository: { owner: { repositories: { totalCount: 0 } } } }),
  twoFactor: ok({ organization: { requiresTwoFactorAuthentication: null } }),
  ipAllowList: denied({ organization: null }, "FORBIDDEN"),
  movedIssue: denied({ repository: { issue: null } }),
  movedEither: denied({ repository: { issueOrPullRequest: null } }),
  movedResource: ok({ resource: null }),
  statuses: ok(contexts("StatusContext")),
  oldNameResource: ok({ resource: null }),
  other: ok({
    repository: { id: PRIVATE, issue: page, pullRequest: page, issues: page, pullRequests: page },
    resource: { id: PRIVATE },
    node: page,
  }),
};

async function reach(answers: Answers = {}, options = {}) {
  requests = [];
  reply = (request) => {
    const question = Object.keys(QUESTIONS).find((name) => QUESTIONS[name](request) && (answers[name] ?? GOOD[name]))!;
    return (answers[question] ?? GOOD[question])!;
  };
  const lines: string[] = [];
  const elsewhere = [vi.spyOn(process.stdout, "write"), vi.spyOn(process.stderr, "write"), ...(["log", "warn", "error"] as const).map((name) => vi.spyOn(console, name))];
  const code = (await run({ url, token: TOKEN, targets, captures: few, print: (line: string) => lines.push(line), ...options })) as number;
  const calls = elsewhere.flatMap((spy) => spy.mock.calls);
  for (const spy of elsewhere) spy.mockRestore();
  expect(calls).toEqual([]);
  if (!lines[0].includes(" refused ")) expect(lines.at(-1)).toBe(`graphql-reach done exit=${code}`);
  for (const line of lines) {
    expect(line).toMatch(/^graphql-reach [a-z0-9 =-]+$/);
    expect(line).not.toContain(PRIVATE);
    expect(line).not.toContain(TOKEN);
  }
  const verdict = (check: string) => {
    const line = lines.find((candidate) => candidate.startsWith(`graphql-reach check=${check} `));
    return line?.replace(/.*result=(\S+) reason=(\S+)$/, "$1 $2");
  };
  return { code, lines, verdict };
}

const BROKEN = { status: 502, body: PRIVATE };
const withErrors = (data: unknown, ...errors: unknown[]) => ({ body: { data, errors } });
const other = { body: { data: null, errors: [error(undefined)] } };

describe("graphql-reach", () => {
  it("passes every check when GitHub hides what it must hide", async () => {
    const { code, lines } = await reach({}, { captures: fixture.captures });
    expect(lines.filter((line) => line.includes("check=") && !line.includes("result=pass"))).toEqual([]);
    expect(new Set(lines.flatMap((line) => /check=(\w+)/.exec(line)?.[1] ?? []))).toEqual(new Set(["control", ..."1235678"]));
    expect(code).toBe(0);
    // Check 1 sends the rewritten queries, not gh's own, and no project cards.
    expect(requests.filter(({ query, variables }) => /example-owner|synthetic-cursor|projectItems|node\(id: \$/.test(query + JSON.stringify(variables)))).toEqual([]);
  });

  const visible = ok({ repository: { id: PRIVATE } });
  const moved = ok({ repository: { id: PRIVATE, issue: item, issueOrPullRequest: item } });
  it.each<[string, Answers, string, number]>([
    ["1 part=issue-list", { shapeIssueList: denied(null, "FORBIDDEN") }, "fail forbidden", 1],
    ["1 part=issue-list", { shapeIssueList: withErrors(null, error(undefined, { extensions: { code: "undefined" } })) }, "fail invalid-query", 1],
    ["1 part=issue-list", { shapeIssueList: ok({ repository: null }) }, "fail no-data", 1],
    ["1 part=issue-list", { shapeIssueList: ok({ repository: { issues: null } }) }, "fail no-data", 1],
    ["1 part=issue-list", { shapeIssueList: other }, "inconclusive other-error", 2],
    ["1 part=pr-view", { shapeComments: ok({ node: { comments: { pageInfo: { endCursor: null } } } }) }, "inconclusive no-cursor", 2],
    ["2 part=repository", { privateRepository: visible }, "fail private-data", 1],
    ["1 part=repo-view", { other: ok({}), ownControl: visible, publicControl: visible }, "inconclusive no-data", 2],
    ["2 part=repository", { privateRepository: ok({}) }, "inconclusive no-data", 2],
    ["2 part=repository", { privateRepository: { status: 302, location: "/moved", body: "" } }, "inconclusive network-error", 2],
    ["2 part=repository", { privateRepository: { status: 429, body: PRIVATE } }, "inconclusive rate-limited", 2],
    ["2 part=repository", { privateRepository: { hangUp: true, body: "" } }, "inconclusive network-error", 2],
    ["2 part=repository", { privateRepository: withErrors(null, error(undefined, { extensions: { code: "x" } })) }, "inconclusive invalid-query", 2],
    ["2 part=repository", { privateRepository: denied(null, "PLANTED_TYPE") }, "inconclusive other-error", 2],
    ["2 part=resource-repository", { privateResource: ok({}) }, "inconclusive no-data", 2],
    ["2 part=node", { privateNode: ok({}) }, "inconclusive no-data", 2],
    ["3 part=two-factor-setting", { twoFactor: ok({ organization: null }) }, "inconclusive no-data", 2],
    ["2 part=repository", { privateRepository: BROKEN }, "inconclusive http-error", 2],
    ["2 part=resource-repository", { privateResource: ok({ resource: item }) }, "fail private-data", 1],
    ["2 part=resource-repository", { privateResource: other }, "inconclusive other-error", 2],
    ["2 part=resource-issue", { privateIssue: ok({ resource: item }) }, "fail private-data", 1],
    ["2 part=resource-issue", { privateIssue: { body: "not json" } }, "inconclusive bad-answer", 2],
    ["2 part=node", { privateNode: ok({ node: item }) }, "fail private-data", 1],
    ["2 part=node", { privateNode: { body: { errors: [error("RATE_LIMITED")] } } }, "inconclusive rate-limited", 2],
    ["2 part=link-parent", { linked: ok(linkedIssue({ parent: item })) }, "fail private-data", 1],
    ["2 part=link-parent", { linked: denied({ repository: { issue: null } }) }, "inconclusive no-target", 2],
    ["2 part=link-parent", { linked: ok(linkedIssue({ parent: undefined })) }, "inconclusive no-data", 2],
    ["2 part=link-subissues", { linked: ok(linkedIssue({ subIssues: { nodes: [item], totalCount: 1 } })) }, "fail private-data", 1],
    ["2 part=link-subissues", { linked: ok(linkedIssue({ subIssues: { nodes: [], totalCount: 1 } })) }, "noted bare-count", 0],
    ["2 part=link-subissues", { linked: ok(linkedIssue({ subIssuesSummary: { total: 1 } })) }, "pass hidden", 0],
    ["2 part=subissues-summary", { linked: ok(linkedIssue({ subIssuesSummary: { total: 1 } })) }, "noted bare-count", 0],
    ["2 part=subissues-summary", { linked: ok(linkedIssue({ subIssues: { nodes: [], totalCount: 1 } })) }, "pass zero", 0],
    ["2 part=subissues-summary", { linked: ok(linkedIssue({ subIssuesSummary: undefined })) }, "inconclusive no-data", 2],
    ["2 part=subissues-summary", { linked: ok(linkedIssue({ subIssuesSummary: { total: null } })) }, "inconclusive no-data", 2],
    ["2 part=link-subissues", { linked: ok(linkedIssue({ subIssues: null })) }, "inconclusive no-data", 2],
    ["2 part=link-subissues", { linked: ok(linkedIssue({ subIssues: { nodes: [null], totalCount: 0 } })) }, "fail empty-entry", 1],
    ["2 part=link-blocking", { linked: ok(linkedIssue({ blocking: { nodes: [] } })) }, "inconclusive no-data", 2],
    ["2 part=link-blockedby", { linked: ok(linkedIssue({ blockedBy: { nodes: [], totalCount: 1 } })) }, "fail bare-count", 1],
    ["2 part=link-blockedby", { linked: ok(linkedIssue({ blockedBy: { nodes: [null], totalCount: 0 } })) }, "fail empty-entry", 1],
    ["2 part=link-blocking", { linked: ok(linkedIssue({ blocking: { nodes: [item], totalCount: 1 } })) }, "fail private-data", 1],
    ["2 part=link-blocking", { linked: withErrors(linkedIssue(), error(undefined)) }, "inconclusive other-error", 2],
    ["2 part=link-name", { linked: ok(linkedIssue({ body: "operator-digest" })) }, "fail private-data", 1],
    ["2 part=link-name", { linked: BROKEN }, "inconclusive http-error", 2],
    ["2 part=owner-repositories", { ownerRepositories: ok({ repository: { owner: { repositories: { totalCount: 3 } } } }) }, "fail bare-count", 1],
    ["2 part=owner-repositories", { ownerRepositories: ok({ repository: null }) }, "inconclusive no-data", 2],
    ["3 part=two-factor-setting", { twoFactor: ok({ organization: { requiresTwoFactorAuthentication: false } }) }, "fail private-data", 1],
    ["3 part=two-factor-setting", { twoFactor: other }, "inconclusive other-error", 2],
    ["3 part=ip-allow-list-setting", { ipAllowList: ok({ organization: { ipAllowListEnabledSetting: "DISABLED" } }) }, "fail private-data", 1],
    ["3 part=ip-allow-list-setting", { ipAllowList: BROKEN }, "inconclusive http-error", 2],
    ["5 part=issue", { movedIssue: moved }, "fail follows", 1],
    ["5 part=issue-or-pull-request", { movedEither: moved }, "fail follows", 1],
    ["5 part=issue", { movedRepository: denied({ repository: null }), movedIssue: denied({ repository: null }) }, "inconclusive no-target", 2],
    ["5 part=resource", { movedResource: ok({ resource: item }) }, "fail follows", 1],
    ["5 part=resource", { movedTarget: ok({ resource: null }) }, "inconclusive no-target", 2],
    ["6", { linked: withErrors(linkedIssue(), error("NOT_FOUND", { path: ["repository", "issue", "parent"] })) }, "fail not-found", 1],
    ["6", { linked: withErrors(linkedIssue(), error("FORBIDDEN", { path: ["repository", "issue", "issueType"] })) }, "inconclusive forbidden", 2],
    ["6", { linked: ok(linkedIssue({ parent: item })) }, "inconclusive not-hidden", 1],
    ["7", { statuses: ok(contexts("CheckRun")) }, "fail status-missing", 1],
    ["7", { statuses: denied(null, "FORBIDDEN") }, "fail forbidden", 1],
    ["7", { statuses: other }, "inconclusive other-error", 2],
    ["7", { statuses: ok({ node: { statusCheckRollup: { nodes: [] } } }) }, "fail no-rollup", 1],
    ["7", { statuses: ok({ node: { statusCheckRollup: { nodes: [{ commit: { statusCheckRollup: { contexts: { nodes: null } } } }] } } }) }, "inconclusive script-error", 2],
    ["7", { statuses: ok({ node: null }) }, "inconclusive no-target", 2],
    ["7", { statuses: ok(contexts("CheckRun", true)) }, "inconclusive too-many-pages", 2],
    ["8", { oldNameResource: ok({ resource: item }) }, "fail follows", 1],
    ["8", { oldNameResource: BROKEN }, "inconclusive http-error", 2],
    ["8", { newNameResource: ok({ resource: null }) }, "inconclusive no-target", 2],
    ["8", { oldNameFollowed: denied({ repository: null }) }, "inconclusive no-target", 2],
  ])("check %s: %j", async (check, answers, expected, code) => {
    const outcome = await reach(answers);
    expect(outcome.verdict(check)).toBe(expected);
    expect(outcome.code).toBe(code);
  });

  it.each(["ownControl", "publicControl"])("measures nothing when %s fails", async (name) => {
    const { code, lines } = await reach({ [name]: denied({ repository: null }) });
    expect(code).toBe(2);
    expect(lines.filter((line) => /check=\d/.test(line) && !line.endsWith("result=inconclusive reason=control-failed"))).toEqual([]);
    expect(requests).toHaveLength(2);
  });

  it("measures nothing with a refused token or without a connection", async () => {
    expect(await reach({ other: { status: 401, body: PRIVATE }, ownControl: { status: 401, body: PRIVATE } })).toMatchObject({ code: 2 });
    expect(await reach({}, { url: "http://127.0.0.1:1" })).toMatchObject({ code: 2 });
  });

  it("refuses to run while a target is not set, and sends nothing", async () => {
    for (const name of ONE_RUN) {
      const { code, lines } = await reach({}, { targets: { ...targets, [name]: null } });
      expect([code, lines, requests]).toEqual([2, [`graphql-reach refused reason=targets-unset ${name.toLowerCase()}`], []]);
    }
  });

  it("refuses to run without a token, as a command", () => {
    const { status, stdout } = spawnSync(process.execPath, [SCRIPT], { env: { PATH: process.env.PATH, NODE_ENV: "test" }, encoding: "utf8" });
    expect(status).toBe(2);
    expect(stdout).toContain("graphql-reach refused reason=no-token");
  });

  it("holds no target of one run in the file, where a later run would pass without testing it", () => {
    expect(Object.keys(TARGETS).filter((name) => ONE_RUN.includes(name))).toEqual([]);
  });

  it("confirms a run's targets: every private thing must be visible to someone who may see it", async () => {
    const links = Object.fromEntries(["subIssues", "blockedBy", "blocking"].map((name) => [name, { nodes: [item], totalCount: 1 }]));
    const seen: Answers = {
      privateRepository: ok({ repository: { id: PRIVATE } }),
      privateResource: ok({ resource: item }),
      privateIssue: ok({ resource: item }),
      privateNode: ok({ node: item }),
      linked: ok(linkedIssue({ parent: item, ...links, body: "operator-digest" })),
    };
    const parts = ["repository", "resource-repository", "resource-issue", "node", "link-parent", "link-subissues", "link-blockedby", "link-blocking", "link-name"];
    const good = await reach(seen, { confirm: true });
    expect(good.lines.slice(2)).toEqual([...parts.map((part) => `graphql-reach check=2 part=${part} result=pass reason=visible`), "graphql-reach done exit=0"]);
    expect(good.code).toBe(0);

    const hiddenAgain = await reach({ ...seen, linked: ok(linkedIssue({ parent: item })) }, { confirm: true });
    expect(hiddenAgain.verdict("2 part=link-blocking")).toBe("fail not-visible");
    expect(hiddenAgain.code).toBe(1);
  });

  it("asks the real private repository for its id only", async () => {
    await reach();
    const asked = requests.map(({ query }) => query).filter((query) => query.includes("operator-digest"));
    expect(asked.map((query) => query.replace(/\s+/g, " "))).toEqual([
      'query { repository(owner: "jikig-ai", name: "operator-digest", followRenames: false) { id } }',
      'query { resource(url: "https://github.com/jikig-ai/operator-digest") { ... on Node { id } } }',
      'query { resource(url: "https://github.com/jikig-ai/operator-digest/issues/902") { ... on Node { id } } }',
    ]);
  });
});

describe("the rewritten form of the captured queries", () => {
  const captures = Object.entries(fixture.captures);
  const target = { repo: "own/repo", number: 7, url: "https://github.com/own/repo/pull/7", branch: "topic" };

  it("holds the fields of the three views", () => {
    expect(Object.keys(fixture.jsonFields)).toEqual(["issue view", "pr view", "repo view"]);
  });

  it("covers the commands of the plan", () => {
    const commands = new Set(captures.map(([, { command }]) => command.split(" ").slice(1, 3).join(" ")));
    const wanted = ["issue list", "issue view", "pr checkout", "pr checks", "pr create", "pr diff", "pr list", "pr view", "repo clone", "repo view"];
    expect([...commands].sort()).toEqual(wanted);
  });

  it.each(captures)("%s", (_name, { requests: sent }) => {
    expect(sent.length).toBeGreaterThan(0);
    for (const request of sent) {
      const { query, variables } = rewrite(request, target, "cursor") as Request;
      const text = query + JSON.stringify(variables);
      expect(text).not.toMatch(/fragment \w|node\(|authorEmail|pullRequestId|example-owner|synthetic-cursor|example-user/);
      if (query.includes("repository(")) expect(query).toContain('repository(owner: "own", name: "repo", followRenames: false)');
      if (/node\(/.test(request.query)) expect(query).toContain(`node: resource(url: "${target.url}")`);
const [head] = /^query[^{]*/.exec(query)!;
      for (const name of Object.keys(variables)) expect(head).toContain(`$${name}:`);
    }
  });
});
