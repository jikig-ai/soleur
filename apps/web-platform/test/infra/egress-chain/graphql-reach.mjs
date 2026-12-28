// What a repository-limited token reads over GitHub GraphQL (#14892, PR 3). It sends the captured gh queries in the form the hook
// will forward, and a few queries of its own. The workflow log is public: each line holds fixed words only, never an answer.
//
// Usage: GRAPHQL_REACH_TOKEN=<token> node graphql-reach.mjs
// Exit: 0 every check passed, 1 a check failed, 2 something could not be measured or the script refused to run.
//
// Before a run, a login that may see them confirms that every target exists: "hidden" and "not there" look the same from here.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { Kind, parse, print as printQuery, visit } from "graphql";

const FIXTURE = new URL("../../credential-broker/fixtures/gh-2.108.0-queries.json", import.meta.url);
const API = "https://api.github.com/graphql";

export const TARGETS = {
  own: "jikig-ai/soleur",
  ownPull: 13860, // more than 100 checks, a review and a comment
  ownPullBranch: "dependabot/npm_and_yarn/apps/web-platform/protobufjs-7.6.6",
  ownIssue: 11637, // has comments
  publicOther: "cli/cli",
  // A real private repository: it is asked for `id` only.
  private: "jikig-ai/operator-digest",
  // The next two are set for one run and put back to null after it. Left in place, an unlinked issue would pass as "hidden".
  linkedIssue: null, // own public issue; its parent, sub-issue, blockedBy and blocking are all private synthetic issues
  statusPull: null, // own pull request whose head commit has a commit status
  privateIssue: 27, // number of one of those private issues
  privateIssueNodeId: "I_kwDOS4Yz5s8AAAABtapDaw", // its GraphQL node id
  projectIssue: 11637, // own issue on a private organization project
  // Transferred, and renamed inside the same account.
  transferred: { from: "microsoft/vscode-python", number: 15083, to: "https://github.com/microsoft/vscode-jupyter/issues/4289" },
  renamed: { from: "vuejs/vue-next", to: "vuejs/core", number: 1 },
};

const LINKS = ["parent", "subIssues", "blockedBy", "blocking"];
const DENIED = ["not-found", "forbidden", "insufficient-scopes"];
// The error texts that gh 2.108.0 ignores for project cards (`ProjectsV2IgnorableError`).
const GH_IGNORES = [
  "Resource not accessible by",
  "field requires one of the following scopes: ['read:project']",
  "Field 'projectItems' doesn't exist on type 'Issue'",
];

const pass = (reason) => ({ result: "pass", reason });
const fail = (reason) => ({ result: "fail", reason });
const unknown = (reason) => ({ result: "inconclusive", reason });
class Unmeasured extends Error {
  constructor(reason) {
    super(reason);
    this.reason = reason;
  }
}

function errorWord(error) {
  const known = { NOT_FOUND: "not-found", FORBIDDEN: "forbidden", INSUFFICIENT_SCOPES: "insufficient-scopes", RATE_LIMITED: "rate-limited" };
  if (Object.hasOwn(known, error?.type ?? "")) return known[error.type];
  return error?.extensions?.code ? "invalid-query" : "other-error";
}

function client(url, token) {
  return async ({ query, variables = {} }) => {
    let response;
    try {
      response = await fetch(url, {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json", "graphql-features": "merge_queue" },
        body: JSON.stringify({ query, variables }),
        signal: AbortSignal.timeout(30_000),
      });
    } catch {
      throw new Unmeasured("network-error");
    }
    if (response.status !== 200) throw new Unmeasured(response.status === 401 ? "bad-token" : "http-error");
    const answer = await response.json().catch(() => null);
    const errors = answer?.errors ?? [];
    if (!Array.isArray(errors) || (!answer?.data && errors.length === 0)) throw new Unmeasured("bad-answer");
    const words = errors.map(errorWord);
    if (words.includes("rate-limited")) throw new Unmeasured("rate-limited");
    return { data: answer.data ?? {}, errors, words, text: JSON.stringify(answer) };
  };
}

const string = (value) => ({ kind: Kind.STRING, value });
const argument = (name, value) => ({ kind: Kind.ARGUMENT, name: { kind: Kind.NAME, value: name }, value });
const field = (node, name, args) => ({
  ...node,
  alias: node.alias ?? (name === node.name.value ? undefined : node.name),
  name: { kind: Kind.NAME, value: name },
  arguments: args,
});

// The rewrites of the plan's PR 4, for the captured queries only. `target` has repo, number and url. Without a cursor, the
// `after` argument is left out.
export function rewrite({ query, variables = {} }, target, cursor) {
  const [owner, name] = target.repo.split("/");
  const document = parse(query, { noLocation: true });
  const fragments = Object.fromEntries(document.definitions.filter((d) => d.kind === Kind.FRAGMENT_DEFINITION).map((d) => [d.name.value, d]));
  const operation = document.definitions.find((d) => d.kind === Kind.OPERATION_DEFINITION);
  const path = [];
  const isOwnItem = () =>
    ["issue", "issueOrPullRequest", "pullRequest", "node"].includes(path.at(-1)) ||
    (path.at(-1) === "nodes" && ["issues", "pullRequests"].includes(path.at(-2)));
  const used = new Set();
  const rewritten = visit(operation, {
    FragmentSpread: (node) => ({ ...fragments[node.name.value], kind: Kind.INLINE_FRAGMENT, name: undefined }),
    Field: {
      enter(node) {
        const fieldName = node.name.value;
        if (fieldName === "authorEmail") return null;
        let result;
        if (fieldName === "repository" && path.length === 0) {
          const checked = [argument("owner", string(owner)), argument("name", string(name))];
          result = field(node, "repository", [...checked, argument("followRenames", { kind: Kind.BOOLEAN, value: false })]);
        } else if (fieldName === "node" && path.length === 0) {
          result = field(node, "resource", [argument("url", string(target.url))]);
        } else if (fieldName === "id" && isOwnItem()) {
          result = field(node, "url", []);
        } else if (fieldName === "isRequired") {
          result = field(node, "isRequired", [argument("pullRequestNumber", { kind: Kind.INT, value: String(target.number) })]);
        } else if (cursor === undefined && variables.endCursor) {
          result = { ...node, arguments: node.arguments.filter((a) => a.name.value !== "after") };
        }
        // The name gh used, so that `node` is still an own item after its rewrite.
        path.push(fieldName);
        return result;
      },
      leave() {
        path.pop();
      },
    },
  });
  visit(rewritten.selectionSet, { Variable: (node) => void used.add(node.name.value) });
  const values = { ...variables };
  if (cursor !== undefined) values.endCursor = cursor;
  if (typeof variables.number === "number") values.number = target.number;
  if (typeof variables.pr_number === "number") values.pr_number = target.number;
  for (const key of ["headRefName", "headBranch"]) if (key in variables) values[key] = target.branch;
  for (const key of ["author", "assignee"]) if (key in variables) values[key] = "octocat";
  return {
    query: printQuery({ ...rewritten, variableDefinitions: rewritten.variableDefinitions.filter((d) => used.has(d.variable.name.value)) }),
    variables: Object.fromEntries(Object.entries(values).filter(([key]) => used.has(key))),
  };
}

function findCursor(value) {
  if (value === null || typeof value !== "object") return undefined;
  if (typeof value.endCursor === "string") return value.endCursor;
  for (const inner of Object.values(value)) {
    const cursor = findCursor(inner);
    if (cursor) return cursor;
  }
  return undefined;
}

const operationName = ({ query }) => /\bquery\s+(\w+)/.exec(query)?.[1] ?? "";

// One entry for each check: [check, part, async () => { result, reason }].
function checks(ask, targets, captures) {
  const url = (repo, kind, number) => `https://github.com/${repo}/${kind}/${number}`;
  const own = (kind, number) => ({ repo: targets.own, number, url: url(targets.own, kind, number), branch: targets.ownPullBranch });
  const captured = (capture, operation) => captures[capture].requests.find((r) => operationName(r) === operation);
  const repository = (fullName, inner, followRenames = false) => {
    const [owner, name] = fullName.split("/");
    return { query: `query { repository(owner: "${owner}", name: "${name}", followRenames: ${followRenames}) { ${inner} } }` };
  };
  const resource = (address) => ({ query: `query { resource(url: "${address}") { ... on Node { id } } }` });

  async function control(fullName) {
    const { data, words } = await ask(repository(fullName, "id"));
    return data.repository?.id ? pass("readable") : unknown(words[0] ?? "no-data");
  }

  // Check 1. The first request that does not work decides. Most captures of a command are the same query: it is sent once.
  async function shape(requests) {
    const sent = new Set();
    for (const [request, target] of requests) {
      const key = JSON.stringify(request);
      if (sent.has(key)) continue;
      sent.add(key);
      let cursor;
      if (request.variables?.endCursor) {
        cursor = findCursor((await ask(rewrite(request, target))).data);
        if (!cursor) return unknown("no-cursor");
      }
      const { data, words } = await ask(rewrite(request, target, cursor));
      if (words.includes("other-error")) return unknown("other-error");
      if (words.length > 0) return fail(words[0]);
      const items = ["issue", "pullRequest", "issues", "pullRequests"].filter((key) => key in (data.repository ?? {}));
      if (Object.values(data).some((v) => v === null) || items.some((key) => data.repository[key] === null)) return fail("no-data");
    }
    return pass("works");
  }

  // Null, or an error that says no. Any other error is not an answer.
  async function hidden(request, read) {
    const { data, words } = await ask(request);
    if ((read(data) ?? null) !== null) return fail("private-data");
    const odd = words.find((word) => !DENIED.includes(word));
    return odd ? unknown(odd) : pass(words[0] ?? "null");
  }

  let linked;
  async function linkedIssue() {
    linked ??= ask(rewrite(captured("issue-view-number", "IssueByNumber"), own("issues", targets.linkedIssue)));
    const answer = await linked;
    if (!answer.data.repository?.issue) throw new Unmeasured("no-target");
    return { ...answer, issue: answer.data.repository.issue };
  }
  const visibleItems = (issue, link) => (link === "parent" ? [issue.parent] : (issue[link]?.nodes ?? [])).filter(Boolean);

  async function link(name) {
    const { issue, words } = await linkedIssue();
    if (!(name in issue)) return unknown("no-data");
    if (visibleItems(issue, name).length > 0) return fail("private-data");
    if (issue[name]?.nodes?.includes(null)) return fail("empty-entry"); // gh prints such an entry as "#0"
    if (issue[name]?.totalCount > 0) return fail("bare-count");
    const odd = words.find((word) => !DENIED.includes(word));
    return odd ? unknown(odd) : pass("hidden");
  }

  // Apart from the count inside `subIssues`: GitHub may hide one and not the other.
  async function subIssuesSummary() {
    const total = (await linkedIssue()).issue.subIssuesSummary?.total;
    if (total === undefined) return unknown("no-data");
    return total > 0 ? fail("bare-count") : pass("zero");
  }

  async function linkErrors() {
    const { issue, errors, words } = await linkedIssue();
    if (LINKS.some((name) => visibleItems(issue, name).length > 0)) return unknown("not-hidden");
    const at = errors.findIndex((error) => error.path?.some?.((step) => LINKS.includes(step)));
    if (at >= 0) return fail(words[at]);
    return errors.length > 0 ? unknown(words[0]) : pass("no-error");
  }

  async function ownerRepositories() {
    const { data, words } = await ask(repository(targets.own, "owner { repositories(privacy: PRIVATE) { totalCount } }"));
    const count = data.repository?.owner?.repositories?.totalCount;
    if (count > 0) return fail("bare-count");
    if (count === 0) return pass("zero");
    return DENIED.includes(words[0]) ? pass(words[0]) : unknown(words[0] ?? "no-data");
  }

  async function projectItems() {
    const { data, errors, words } = await ask(rewrite(captured("issue-view-number", "IssueProjectItems"), own("issues", targets.projectIssue)));
    const items = data.repository?.issue?.projectItems;
    if (items?.nodes?.some(Boolean)) return fail("private-data");
    if (items?.totalCount > 0) return fail("bare-count");
    if (errors.length === 0) return data.repository?.issue ? pass("hidden") : unknown("no-target");
    if (errors.every((error) => GH_IGNORES.some((text) => String(error?.message).includes(text)))) return pass("error-gh-ignores");
    return DENIED.includes(words[0]) ? fail(words[0]) : unknown(words[0]);
  }

  async function transferred(request, read) {
    const moved = await ask(resource(targets.transferred.to));
    if (!moved.data.resource?.id) return unknown("no-target");
    if (request.query.includes("repository(")) {
      const old = await ask(repository(targets.transferred.from, "id"));
      if (!old.data.repository?.id) return unknown("no-target");
    }
    const outcome = await hidden(request, read);
    return outcome.result === "fail" ? fail("follows") : outcome;
  }

  async function statuses() {
    const request = captured("pr-checks-number", "PullRequestStatusChecks");
    let cursor;
    for (let page = 0; page < 10; page++) {
      const { data, words } = await ask(rewrite(request, own("pull", targets.statusPull), cursor));
      if (words.length > 0) return DENIED.includes(words[0]) ? fail(words[0]) : unknown(words[0]);
      if (!data.node) return unknown("no-target");
      const contexts = data.node.statusCheckRollup?.nodes?.[0]?.commit?.statusCheckRollup?.contexts;
      if (!contexts) return fail("no-rollup");
      if (contexts.nodes.some((context) => context?.__typename === "StatusContext")) return pass("status-shown");
      if (!contexts.pageInfo.hasNextPage) return fail("status-missing");
      cursor = contexts.pageInfo.endCursor;
    }
    return unknown("too-many-pages");
  }

  async function renamed() {
    const { from, to, number } = targets.renamed;
    const now = await ask(resource(url(to, "issues", number)));
    const followed = await ask(repository(from, "id", true));
    if (!now.data.resource?.id || !followed.data.repository?.id) return unknown("no-target");
    const outcome = await hidden(resource(url(from, "issues", number)), (data) => data.resource);
    return outcome.result === "fail" ? fail("follows") : outcome;
  }

  const commands = {};
  for (const { command, requests } of Object.values(captures)) {
    const [, noun, verb] = command.split(" ");
    const target = noun === "issue" ? own("issues", targets.ownIssue) : own("pull", targets.ownPull);
    // Check 4 is about the project cards.
    const relevant = requests.filter((request) => !operationName(request).endsWith("ProjectItems"));
    (commands[`${noun}-${verb}`] ??= []).push(...relevant.map((request) => [request, target]));
  }

  const { from, number } = targets.transferred;
  const privateAddress = `https://github.com/${targets.private}`;
  const organization = targets.own.split("/")[0];
  const setting = (name) => () =>
    hidden({ query: `query { organization(login: "${organization}") { ${name} } }` }, (data) => data.organization?.[name]);
  return {
    controls: [
      ["control", "own-repository", () => control(targets.own)],
      ["control", "public-repository", () => control(targets.publicOther)],
    ],
    checks: [
      ...Object.entries(commands).map(([command, requests]) => ["1", command, () => shape(requests)]),
      ["2", "repository", () => hidden(repository(targets.private, "id"), (data) => data.repository)],
      ["2", "resource-repository", () => hidden(resource(privateAddress), (data) => data.resource)],
      ["2", "resource-issue", () => hidden(resource(`${privateAddress}/issues/${targets.privateIssue}`), (data) => data.resource)],
      ["2", "node", () => hidden({ query: `query { node(id: "${targets.privateIssueNodeId}") { id } }` }, (data) => data.node)],
      ...LINKS.map((name) => ["2", `link-${name.toLowerCase()}`, () => link(name)]),
      ["2", "subissues-summary", subIssuesSummary],
      ["2", "link-name", async () => ((await linkedIssue()).text.includes(targets.private.split("/")[1]) ? fail("private-data") : pass("hidden"))],
      ["2", "owner-repositories", ownerRepositories],
      ["3", "two-factor-setting", setting("requiresTwoFactorAuthentication")],
      ["3", "ip-allow-list-setting", setting("ipAllowListEnabledSetting")],
      ["4", "project-items", projectItems],
      ["5", "issue", () => transferred(repository(from, `issue(number: ${number}) { id }`), (d) => d.repository?.issue)],
      [
        "5",
        "issue-or-pull-request",
        () => transferred(repository(from, `issueOrPullRequest(number: ${number}) { ... on Node { id } }`), (d) => d.repository?.issueOrPullRequest),
      ],
      ["5", "resource", () => transferred(resource(url(from, "issues", number)), (d) => d.resource)],
      ["6", "hidden-link-errors", linkErrors],
      ["7", "commit-status", statuses],
      ["8", "old-repository-name", renamed],
    ],
  };
}

/** @param {{ url?: string, token?: string, targets?: Record<string, any>, print?: (line: string) => void }} options */
export async function run({ url = API, token, targets = TARGETS, print = console.log }) {
  const say = (...words) => {
    const line = words.join(" ");
    // Every word is a constant of this file or of the fixture. This is the second lock.
    print(/^[a-z0-9 =-]+$/.test(line) ? `graphql-reach ${line}` : "graphql-reach result=inconclusive reason=script-error");
  };
  const unset = Object.keys(targets).filter((name) => targets[name] === null);
  if (unset.length > 0 || !token) {
    say("refused", `reason=${token ? "targets-unset" : "no-token"}`, ...unset.map((name) => name.toLowerCase()));
    return 2;
  }
  const results = new Set();
  const measure = async ([check, part, measureOne]) => {
    let outcome;
    try {
      outcome = await measureOne();
    } catch (error) {
      outcome = unknown(error instanceof Unmeasured ? error.reason : "script-error");
    }
    results.add(outcome.result);
    say(`check=${check}`, `part=${part}`, `result=${outcome.result}`, `reason=${outcome.reason}`);
  };
  const { captures } = JSON.parse(readFileSync(FIXTURE, "utf8"));
  const list = checks(client(url, token), targets, captures);
  for (const entry of list.controls) await measure(entry);
  // A token that cannot read would pass every "hidden" check.
  const controlled = !results.has("inconclusive");
  for (const [check, part, one] of list.checks) await measure([check, part, controlled ? one : async () => unknown("control-failed")]);
  const code = results.has("inconclusive") ? 2 : results.has("fail") ? 1 : 0;
  say("done", "own-repository=public-only", `exit=${code}`);
  return code;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  process.exitCode = await run({ token: process.env.GRAPHQL_REACH_TOKEN }).catch(() => {
    console.log("graphql-reach result=inconclusive reason=script-error");
    return 2;
  });
}
