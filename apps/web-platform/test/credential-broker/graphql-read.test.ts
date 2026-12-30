// #14892 PR 4: the GraphQL read check. A query leaves with the credential only as the text that `rewriteGraphqlRead` wrote, and
// only when the field table resolves every repository, id and field in it to the session's own repositories. The captured queries
// are what the pinned gh sends (fixtures/gh-queries.json). Everything else here is synthesized.
import { readFileSync } from "node:fs";
import path from "node:path";
import { parse, print } from "graphql/language";
import type { FragmentDefinitionNode, SelectionSetNode } from "graphql/language";
import { describe, expect, it } from "vitest";

import { GRAPHQL_KINDS, PLAIN_ARGUMENTS, ROOT_KIND, SCHEMA_TYPES } from "@/server/credential-broker/graphql-fields";
import { GRAPHQL_MAX_OUTPUT_BYTES, GRAPHQL_MAX_TOKENS, rewriteGraphqlRead } from "@/server/credential-broker/graphql-read";

interface Captured {
  query: string;
  variables?: Record<string, unknown>;
}
interface Fixture {
  captures: Record<string, { command: string; requests: Captured[] }>;
  /** What gh sends for commands that the hook must refuse. */
  refused: Record<string, { command: string; requests: Captured[] }>;
  jsonFields: Record<string, Record<string, { command: string; requests: Captured[] }>>;
}
const FIXTURE: Fixture = JSON.parse(readFileSync(path.join(__dirname, "fixtures/gh-queries.json"), "utf8"));

const OWN = ["example-owner/example-repo", "example-owner/second"];
const PULL = "https://github.com/example-owner/example-repo/pull/1";
const ISSUE = "https://github.com/example-owner/example-repo/issues/1";
const bytes = (value: unknown) => new TextEncoder().encode(typeof value === "string" ? value : JSON.stringify(value));

/** The refusal subreason, or the new query on one line and the new variables. */
function send(value: unknown, repositories: readonly string[] = OWN): string | { query: string; variables?: Record<string, unknown> } {
  const read = rewriteGraphqlRead(bytes(value), repositories);
  if (!read.ok) return read.subreason;
  const body = JSON.parse(new TextDecoder().decode(read.body));
  return { ...body, query: body.query.replace(/\s+/g, " ").trim() };
}
const flat = (query: string) => print(parse(query)).replace(/\s+/g, " ").trim();
/** The new query of a request that must pass. */
function passed(value: unknown): string {
  const read = send(value);
  if (typeof read === "string") throw new Error(`refused: ${read}`);
  return read.query;
}
const own = (inner: string) => `{ repository(owner: "example-owner", name: "example-repo") { ${inner} } }`;
const ownOut = (inner: string) => `{ repository(owner: "example-owner", name: "example-repo", followRenames: false) { ${inner} } }`;

describe("what GitHub gets for `gh pr checks`", () => {
  const requests = Object.entries(FIXTURE.captures).filter(([name]) => name.startsWith("pr-checks")).flatMap(([, c]) => c.requests);
  const named = (operation: string) => requests.find(({ query }) => query.includes(`query ${operation}(`) || query.includes(`query ${operation}{`));

  it("passes every request of every form of the command", () => {
    expect(requests.length).toBeGreaterThan(20);
    for (const request of requests) expect(send(request), request.query).toBeTypeOf("object");
  });

  it("the pull request by number: literals, no renames, and the address in place of the id", () => {
    expect(send(named("PullRequestByNumber"))).toEqual({
      query: flat(`query PullRequestByNumber($pr_number: Int!) {
        repository(owner: "example-owner", name: "example-repo", followRenames: false) { pullRequest(number: $pr_number) { number headRefName id: url } }
      }`),
      variables: { pr_number: expect.any(Number) },
    });
  });

  it("the checks: `node(id:)` by address, and `isRequired` by number", () => {
    expect(send(named("PullRequestStatusChecks"))).toEqual({
      query: flat(`query PullRequestStatusChecks($endCursor: String) {
        node: resource(url: "${PULL}") { ... on PullRequest { statusCheckRollup: commits(last: 1) { nodes { commit { statusCheckRollup {
          contexts(first: 100, after: $endCursor) {
            nodes {
              __typename
              ... on StatusContext { context state targetUrl createdAt description isRequired(pullRequestNumber: 1) }
              ... on CheckRun { name checkSuite { workflowRun { event workflow { name } } } status conclusion startedAt completedAt detailsUrl isRequired(pullRequestNumber: 1) }
            }
            pageInfo { hasNextPage endCursor }
          }
        } } } } } }
      }`),
    });
  });

  it("the schema questions, with the type name as a literal", () => {
    expect(passed(named("PullRequest_fields2"))).toBe(flat('query PullRequest_fields2 { WorkflowRun: __type(name: "WorkflowRun") { fields(includeDeprecated: true) { name } } }'));
    expect(passed({ query: "query($t: String!) { __type(name: $t) { fields { name } } }", variables: { t: "PullRequest" } })).toBe('{ __type(name: "PullRequest") { fields { name } } }');
    expect(send({ query: '{ __type(name: "User") { fields { name } } }' })).toBe("graphql-field");
  });

  // Guard 1, row 18.
  it("does not depend on gh's aliases, field order or white space", () => {
    expect(passed({ query: 'query { a: repository(name: "example-repo", owner: "Example-Owner") {\n\n b: pullRequest(number: 1) { id c: id headRefName } } }' })).toBe(
      flat('{ a: repository(owner: "Example-Owner", name: "example-repo", followRenames: false) { b: pullRequest(number: 1) { id: url c: url headRefName } } }'),
    );
  });
});

describe("repositories", () => {
  const byName = (owner: unknown, name: unknown) => ({ query: "query($o: String!, $n: String!) { repository(owner: $o, name: $n) { pullRequest(number: 1) { number } } }", variables: { o: owner, n: name } });

  it.each([
    ["another owner", "someone", "example-repo"],
    ["another name", "example-owner", "other"],
    ["a listed name as a prefix", "example-owner", "example-repo-private"],
    ["a `.git` ending", "example-owner", "example-repo.git"],
    ["a slash in the name", "example-owner", "example-repo/x"],
    ["a blank", "example-owner ", "example-repo"],
    ["an empty owner", "", "example-repo"],
  ])("%s is refused", (_what, owner, name) => {
    expect(send(byName(owner, name))).toBe("graphql-repository");
  });

  // Guard 1, row 12: `"\u212a".toLowerCase()` is "k", and GitHub reads it as one too.
  it("the Kelvin sign is not a k", () => {
    const list = ["kay/kay"];
    expect(send(byName("kay", "KAY"), list)).toBeTypeOf("object");
    expect(send(byName("\u212aay", "kay"), list)).toBe("graphql-repository");
    expect(send(byName("kay", "\u212aay"), list)).toBe("graphql-repository");
    expect(send({ query: '{ node(id: "https://github.com/\u212aay/kay/pull/1") { ... on PullRequest { id } } }' }, list)).toBe("graphql-field");
  });

  it.each([[null], [1], [["example-owner"]], [{}], [undefined]])("an owner that is %j and no text is refused", (owner) => {
    expect(send(byName(owner, "example-repo"))).toBe("graphql-field");
  });

  // Guard 1, row 3.
  it("every one of several is checked", () => {
    const two = (second: string) => ({ query: `{ a: repository(owner: "example-owner", name: "example-repo") { pullRequest(number: 1) { number } } b: repository(owner: "example-owner", name: "${second}") { pullRequest(number: 1) { number } } }` });
    expect(passed(two("second")).match(/followRenames: false/g)).toHaveLength(2);
    expect(send(two("third"))).toBe("graphql-repository");
  });

  // Guard 1, row 7.
  it("a variable's default is what is checked when the variable has no value", () => {
    const query = (name: string) => `query($n: String! = "${name}") { repository(owner: "example-owner", name: $n) { pullRequest(number: 1) { number } } }`;
    expect(send({ query: query("other") })).toBe("graphql-repository");
    expect(send({ query: query("other"), variables: {} })).toBe("graphql-repository");
    expect(passed({ query: query("second") })).toContain('name: "second"');
    expect(passed({ query: query("other"), variables: { n: "second" } })).toContain('name: "second"');
    expect(send({ query: query("second"), variables: { n: null } })).toBe("graphql-field");
  });

  it("the client's own `followRenames` is refused, and so is a missing name", () => {
    expect(send({ query: '{ repository(owner: "example-owner", name: "example-repo", followRenames: true) { pullRequest(number: 1) { number } } }' })).toBe("graphql-field");
    expect(send({ query: '{ repository(owner: "example-owner") { pullRequest(number: 1) { number } } }' })).toBe("graphql-field");
  });
});

describe("addresses in place of ids", () => {
  const node = (id: unknown) => ({ query: "query($id: ID!) { node(id: $id) { ... on PullRequest { number } } }", variables: { id } });

  it("the response name is the alias, or `node`", () => {
    expect(passed(node(PULL))).toBe(`{ node: resource(url: "${PULL}") { ... on PullRequest { number } } }`);
    expect(passed({ query: `{ x: node(id: "${PULL}") { ... on PullRequest { number } } }` })).toBe(`{ x: resource(url: "${PULL}") { ... on PullRequest { number } } }`);
  });

  it("an issue's address stays one", () => {
    expect(passed({ query: `{ node(id: "${ISSUE}") { ... on Issue { number } } }` })).toBe(`{ node: resource(url: "${ISSUE}") { ... on Issue { number } } }`);
  });

  it("the client's spelling of the names is kept", () => {
    expect(passed(node(PULL.replace("example-owner", "Example-OWNER")))).toContain("https://github.com/Example-OWNER/example-repo/pull/1");
  });

  // Guard 1, row 6.
  it.each([
    ["a node id", "PR_kwDOAAAAAM4AAAAA"],
    ["another host", "https://github.example/example-owner/example-repo/pull/1"],
    ["an upper-case host", "https://GitHub.com/example-owner/example-repo/pull/1"],
    ["an upper-case scheme", "HTTPS://github.com/example-owner/example-repo/pull/1"],
    ["http", PULL.replace("https", "http")],
    ["a leading zero", PULL.replace("/1", "/01")],
    ["zero", PULL.replace("/1", "/0")],
    ["a query", `${PULL}?x=1`],
    ["a fragment", `${PULL}#x`],
    ["a final slash", `${PULL}/`],
    ["a page below it", `${PULL}/files`],
    ["a line break after it", `${PULL}\n`],
    ["a repository", "https://github.com/example-owner/example-repo"],
    ["a dot segment", "https://github.com/example-owner/../pull/1"],
    ["a number too long to be one", `${PULL}${"0".repeat(20)}`],
    ["no text", 7],
  ])("%s is refused", (_what, id) => {
    expect(send(node(id))).toBe("graphql-field");
  });

  it("an address of another repository is refused, a listed name as a prefix too", () => {
    expect(send(node("https://github.com/example-owner/example-repo-private/pull/1"))).toBe("graphql-repository");
    expect(send(node("https://github.com/someone/example-repo/pull/1"))).toBe("graphql-repository");
  });

  it("GitHub's own ways in by address or id are not the client's to use", () => {
    expect(send({ query: `{ resource(url: "${PULL}") { ... on PullRequest { number } } }` })).toBe("graphql-field");
    expect(send({ query: `{ nodes(ids: ["${PULL}"]) { ... on PullRequest { number } } }` })).toBe("graphql-field");
  });

  describe("isRequired", () => {
    const required = (id: string, inner: string) => ({
      query: `query($id: ID!, $other: ID) { node(id: $id) { ... on PullRequest { commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 1) { nodes { ... on CheckRun { ${inner} } } } } } } } } } }`,
      variables: { id, other: "https://github.com/example-owner/example-repo/pull/2" },
    });

    it("takes the number of its own `node`", () => {
      expect(passed(required(PULL, "x: isRequired(pullRequestId: $id)"))).toContain("x: isRequired(pullRequestNumber: 1)");
      expect(passed(required(PULL, `isRequired(pullRequestId: "${PULL}")`))).toContain("isRequired(pullRequestNumber: 1)");
    });

    it.each([
      ["another number", PULL, "isRequired(pullRequestId: $other)"],
      ["the same number of another own repository", PULL, 'isRequired(pullRequestId: "https://github.com/example-owner/second/pull/1")'],
      ["a node id", PULL, 'isRequired(pullRequestId: "PR_kwDOAAAAAM4AAAAA")'],
      ["an issue's address", ISSUE, "isRequired(pullRequestId: $id)"],
      ["no argument", PULL, "isRequired"],
      ["a number from the client", PULL, "isRequired(pullRequestNumber: 1)"],
    ])("%s is refused", (_what, id, inner) => {
      expect(send(required(id, inner))).toBe("graphql-field");
    });

    it("without a `node` above it, it is refused", () => {
      const inner = `commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 1) { nodes { ... on CheckRun { isRequired(pullRequestId: "${PULL}") } } } } } } }`;
      expect(send({ query: own(`pullRequest(number: 1) { ${inner} }`) })).toBe("graphql-field");
    });
  });
});

describe("the table is closed", () => {
  // Guard 1, rows 1 and 11.
  it.each(["body2", "constructor", "toString", "__proto__", "hasOwnProperty", "headRef", "baseRef", "timelineItems", "__schema"])("the field `%s` is refused", (name) => {
    expect(send({ query: own(`pullRequest(number: 1) { ${name} }`) })).toBe("graphql-field");
    expect(send({ query: own(name) })).toBe("graphql-field");
    expect(send({ query: `{ ${name} }` })).toBe("graphql-field");
  });

  it.each(["viewer { login }", 'user(login: "x") { login }', 'organization(login: "x") { login }', "rateLimit { cost }", "nodes(ids: []) { id }", "relay { x }"])("the root `%s` is refused", (root) => {
    expect(send({ query: `{ ${root} }` })).toBe("graphql-field");
  });

  it.each(["constructor", "toString", "__proto__", "ref"])("the argument `%s` is refused", (name) => {
    expect(send({ query: own(`pullRequest(number: 1, ${name}: 1) { number }`) })).toBe("graphql-field");
  });

  it.each(["constructor", "toString", "__proto__"])("the variable `%s` has no value unless it was sent", (name) => {
    const query = `query($${name}: String!) { repository(owner: "example-owner", name: $${name}) { pullRequest(number: 1) { number } } }`;
    expect(send({ query })).toBe("graphql-field");
    expect(send(`{"query":${JSON.stringify(query)},"variables":{"${name}":"second"}}`)).toBeTypeOf("object");
    // Its default counts, and not what every object has under that name.
    expect(passed({ query: query.replace("String!", 'String! = "second"'), variables: {} })).toContain('name: "second"');
  });

  // Guard 1, row 10.
  it("a type condition that the table does not have is refused", () => {
    for (const type of ["Node", "User", "Repository", "constructor", "__proto__"]) {
      expect(send({ query: own(`pullRequest(number: 1) { ... on ${type} { number } }`) }), type).toBe("graphql-field");
    }
    expect(passed({ query: own("pullRequest(number: 1) { ... on PullRequest { number } ... { headRefName } }") })).toBe(ownOut("pullRequest(number: 1) { ... on PullRequest { number } ... { headRefName } }"));
  });

  it("a field needs a selection exactly when it leads on", () => {
    expect(send({ query: own("pullRequest(number: 1)") })).toBe("graphql-field");
    expect(send({ query: own("pullRequest(number: 1) { number { x } }") })).toBe("graphql-field");
  });

  // gh asks for the kinds of search, or for the milestone, before it searches; the agent must get the text on filters for those too.
  it("every query of a filtered list gets the text on filters, also the ones before the search", () => {
    const { "issue-list-assignee-me": me, ...searches } = FIXTURE.refused;
    expect(Object.keys(searches)).toHaveLength(6);
    for (const [name, { requests }] of Object.entries(searches)) {
      expect(requests.length, name).toBeGreaterThan(1);
      for (const request of requests) expect(send(request), `${name}: ${request.query.slice(0, 60)}`).toBe("graphql-search");
    }
    // `@me`: gh asks who the login is, and puts the answer in a list that is allowed.
    expect(me.requests.map((r) => send(r)).filter((r) => typeof r === "string")).toEqual(["graphql-field"]);
  });

  it("a search is refused with its own subreason", () => {
    expect(send({ query: '{ search(query: "x", type: ISSUE, first: 1) { issueCount } }' })).toBe("graphql-search");
    expect(send({ query: own("search { x }") })).toBe("graphql-field");
  });
});

describe("fragments", () => {
  it("are written where they are used, and none is sent", () => {
    const query = 'fragment pr on PullRequest { number ...head } fragment head on PullRequest { headRefName id } query Q { repository(owner: "example-owner", name: "example-repo") { pullRequest(number: 1) { ...pr } } }';
    expect(passed({ query })).toBe(`query Q ${ownOut("pullRequest(number: 1) { ... on PullRequest { number ... on PullRequest { headRefName id: url } } }")}`);
  });

  it.each([
    ["one that is not there", "graphql-form", "{ ...gone }"],
    ["one that uses itself", "graphql-form", "{ ...a } fragment a on Query { ...a }"],
    ["two that use each other", "graphql-form", "{ ...a } fragment a on Query { ...b } fragment b on Query { ...a }"],
    ["two of the same name", "graphql-form", `${own("pullRequest(number: 1) { ...a }")} fragment a on PullRequest { number } fragment a on PullRequest { headRefName }`],
  ])("%s is refused", (_what, subreason, query) => {
    expect(send({ query })).toBe(subreason);
  });
});

describe("the form of a request", () => {
  const good = own("pullRequest(number: 1) { number }");

  it.each([
    ["no JSON", "query"],
    ["an array", [{ query: good }]],
    ["no query", { variables: {} }],
    ["a query that is no text", { query: 1 }],
    ["another key", { query: good, extensions: {} }],
    ["variables that are a list", { query: good, variables: [] }],
    ["variables that are text", { query: good, variables: "{}" }],
    ["a syntax error", { query: "{ repository(" }],
    ["an empty query", { query: "" }],
    ["a type definition", { query: `${good} type A { b: Int }` }],
    ["only a fragment", { query: "fragment a on Query { x }" }],
    // Guard 1, row 8.
    ["a second operation", { query: `query A ${good} query B ${good}` }],
    ["a second operation, picked by name", { query: `query A ${good} query B ${good}`, operationName: "A" }],
    ["a directive on a field", { query: own("pullRequest(number: 1) { number @include(if: true) }") }],
    ["a directive on a fragment", { query: own("pullRequest(number: 1) { ... on PullRequest @skip(if: false) { number } }") }],
    ["a directive on a spread", { query: `${own("pullRequest(number: 1) { ...a @skip(if: false) }")} fragment a on PullRequest { number }` }],
    ["a directive on a used fragment", { query: `${own("pullRequest(number: 1) { ...a }")} fragment a on PullRequest @x { number }` }],
    ["a directive on the operation", { query: `query @x ${good}` }],
    ["a directive on a variable", { query: `query($n: Int @x) ${own("pullRequest(number: $n) { number }")}` }],
    // Guard 1, row 13.
    ["an argument twice", { query: '{ repository(owner: "example-owner", name: "example-repo", name: "other") { pullRequest(number: 1) { number } } }' }],
    ["a variable twice", { query: `query($n: Int, $n: Int) ${own("pullRequest(number: $n) { number }")}` }],
    ["a variable that is not defined", { query: own("pullRequest(number: $n) { number }") }],
    ["another operation name", { query: `query A ${good}`, operationName: "B" }],
    ["an operation name for a query without one", { query: good, operationName: "A" }],
    ["an operation name that is no text", { query: `query A ${good}`, operationName: 1 }],
  ])("%s is refused", (_what, body) => {
    expect(send(body)).toBe("graphql-form");
  });

  it("bytes that are no UTF-8, or start with a byte-order mark, are refused", () => {
    const body = bytes({ query: good });
    expect(rewriteGraphqlRead(body, OWN).ok).toBe(true);
    expect(rewriteGraphqlRead(new Uint8Array([0xef, 0xbb, 0xbf, ...body]), OWN)).toEqual({ ok: false, subreason: "graphql-form" });
    const broken = new Uint8Array(body);
    broken[broken.indexOf("e".charCodeAt(0), 12)] = 0xff;
    expect(rewriteGraphqlRead(broken, OWN)).toEqual({ ok: false, subreason: "graphql-form" });
  });

  it("the name of the one operation is accepted and not sent on", () => {
    expect(send({ query: `query A ${good}`, operationName: "A" })).toEqual({ query: `query A ${ownOut("pullRequest(number: 1) { number }")}` });
    expect(send({ query: good, operationName: null, variables: null })).toEqual({ query: ownOut("pullRequest(number: 1) { number }") });
  });

  it("of a key sent twice, only the value that was checked goes on", () => {
    expect(send(`{"query":"{ viewer { login } }","query":${JSON.stringify(good)}}`)).toEqual({ query: ownOut("pullRequest(number: 1) { number }") });
  });

  it.each(["mutation { addStar(input: {}) { clientMutationId } }", "mutation M($i: X!) { a(input: $i) { b } }", "subscription { x }"])("`%s` is a write", (query) => {
    expect(send({ query })).toBe("graphql-write");
  });

  it("the arguments of a list go on as they came", () => {
    const inner = "issues(first: 30, orderBy: {field: CREATED_AT, direction: DESC}, filterBy: {assignee: $a, states: OPEN}) { totalCount }";
    expect(send({ query: `query($a: String) ${own(inner)}`, variables: { a: "x" } })).toEqual({ query: flat(`query ($a: String) ${ownOut(inner)}`), variables: { a: "x" } });
  });

  it("an unused variable is dropped with its value; a used one keeps its type and its default", () => {
    const query = `query($a: Int! = 7, $b: String, $list: [PullRequestState!]! = [OPEN, MERGED]) ${own("pullRequest(number: $a) { number } pullRequests(states: $list, first: 1) { nodes { number } }")}`;
    expect(send({ query, variables: { b: "x", c: "y" } })).toEqual({
      query: `query ($a: Int! = 7, $list: [PullRequestState!]! = [OPEN, MERGED]) ${ownOut("pullRequest(number: $a) { number } pullRequests(states: $list, first: 1) { nodes { number } }")}`,
    });
    expect(send({ query, variables: { a: 3, b: "x" } })).toMatchObject({ variables: { a: 3 } });
  });
});

describe("a fault of ours", () => {
  it("is not the client's: it leaves as it is", () => {
    const query = own("pullRequest(number: 1) { number }");
    expect(() => rewriteGraphqlRead(bytes({ query }), [undefined as unknown as string])).toThrow(TypeError);
  });
});

describe("limits", () => {
  const good = own("pullRequest(number: 1) { number }");

  it("a body of 16 KiB passes and one byte more does not", () => {
    const pad = (size: number) => {
      const body = JSON.stringify({ query: good });
      return new TextEncoder().encode(body + " ".repeat(size - body.length));
    };
    expect(rewriteGraphqlRead(pad(16 * 1024), OWN).ok).toBe(true);
    expect(rewriteGraphqlRead(pad(16 * 1024 + 1), OWN)).toEqual({ ok: false, subreason: "graphql-form" });
  });

  it("more than 1,000 tokens are refused", () => {
    // 21 tokens around the fields.
    expect(send({ query: own(`pullRequest(number: 1) { ${"number ".repeat(979)} }`) })).toBeTypeOf("object");
    expect(send({ query: own(`pullRequest(number: 1) { ${"number ".repeat(980)} }`) })).toBe("graphql-form");
  });

  it("more than 24 levels are refused", () => {
    const deep = (levels: number) => own(`pullRequest(number: 1) { ${"... { ".repeat(levels)} number ${"} ".repeat(levels)} }`);
    // Three levels are the query, the repository and the pull request.
    expect(send({ query: deep(21) })).toBeTypeOf("object");
    expect(send({ query: deep(22) })).toBe("graphql-form");
  });

  it("more than 24 lists or objects inside each other in a used variable are refused; one that is not used is not read", () => {
    const nested = (query: string, levels: number) => `{"query":${JSON.stringify(query)},"variables":{"n":${"[".repeat(levels)}${"]".repeat(levels)}}}`;
    const used = `query($n: Int!) ${own("pullRequest(number: $n) { number }")}`;
    const objects = (levels: number) => nested(used, 0).replace(/"n":(?=})/, () => `"n":${'{"a":'.repeat(levels)}1${"}".repeat(levels)}`);
    for (const at of [(levels: number) => nested(used, levels), objects]) {
      expect(send(at(24))).toBeTypeOf("object");
      for (const levels of [25, 1500]) expect(send(at(levels)), String(levels)).toBe("graphql-form");
    }
    expect(send(nested(good, 7000))).toBeTypeOf("object");
  });

  // Each fragment uses the next one twice, so a short text stands for a very long one.
  const bomb = (levels: number, leaf: string) =>
    `${own("pullRequest(number: 1) { ...f0 }")} ${Array.from({ length: levels }, (_, i) => `fragment f${i} on PullRequest { ...f${i + 1} ...f${i + 1} }`).join(" ")} fragment f${levels} on PullRequest { ${leaf} }`;

  // Written out, the second one has a million fields: the test ends only because the walk stops early.
  it("a fragment bomb is refused by what it would write", () => {
    expect(send({ query: bomb(4, "number") })).toBeTypeOf("object");
    expect(send({ query: bomb(20, "number") })).toBe("graphql-form");
  });

  // Nothing of them is written, so only the count can refuse. 100 uses stay under the token limit.
  it("arguments of a field that is left out count too", () => {
    const args = Array.from({ length: 200 }, (_, i) => `a${i}: 1`).join(" ");
    const times = (n: number) => `${own("issue(number: 1) { ...many }")} fragment many on Issue { ${"...one ".repeat(n)} } fragment one on Issue { subIssuesSummary(${args}) { total } title }`;
    expect(send({ query: times(1) })).toBeTypeOf("object");
    expect(send({ query: times(100) })).toBe("graphql-form");
  });

  // Guard 1, row 14. Under 2,000 selections, so only the size can refuse it.
  it("the output is limited while it is written", () => {
    const alias = "a".repeat(900);
    expect(send({ query: bomb(4, `${alias}: number`) })).toBeTypeOf("object");
    expect(send({ query: bomb(7, `${alias}: number`) })).toBe("graphql-form");
    // A walk that ends says `graphql-projects`, so this one is stopped on the way.
    const cards = `${alias}: number projectItems(first: 1) { totalCount }`;
    expect(send({ query: bomb(4, cards) })).toBe("graphql-projects");
    expect(send({ query: bomb(7, cards) })).toBe("graphql-form");
  });

  // A short fragment is used 1 to 400 times. The whole body is measured at the end, so the limit alone would hide a count that is
  // too low: the count has to refuse first, while one more use would still fit.
  const OTHER = `${"o".repeat(39)}/${"r".repeat(100)}`;
  const [owner, name] = OTHER.split("/");
  const LONG = "v".repeat(900);
  it.each<[what: string, costly: string, head?: string]>([
    ["text that grows twice, in the query and in the JSON around it", `repository(owner: "example-owner", name: "example-repo") { pullRequests(headRefName: ${JSON.stringify("\u0001".repeat(300))}, first: 1) { totalCount } }`],
    ["a repository's names", `repository(owner: "${owner}", name: "${name}") { id }`],
    ["the address of an item", `node(id: "https://github.com/${OTHER}/pull/1") { ... on PullRequest { number } }`],
    ["the name of a variable", `repository(owner: "example-owner", name: "example-repo") { pullRequests(headRefName: $${LONG}, first: 1) { totalCount } }`, `query($${LONG}: String = "main") `],
    ["the name of an enum", `repository(owner: "example-owner", name: "example-repo") { issues(first: 1, orderBy: ${LONG}) { totalCount } }`],
    ["the key of an object", `repository(owner: "example-owner", name: "example-repo") { issues(first: 1, orderBy: { ${LONG}: 1 }) { totalCount } }`],
  ])("the size that is counted is never less than the size that is written: %s", (_what, costly, head = "") => {
    const sizes = Array.from({ length: 400 }, (_, i) => rewriteGraphqlRead(bytes({ query: `${head}{ ${"...f ".repeat(i + 1)} } fragment f on Query { ${costly} }` }), [...OWN, OTHER])).map((read) => (read.ok ? read.body.length : read.subreason));
    const written = sizes.filter((size) => typeof size === "number");
    const [last, previous] = [written.at(-1) ?? 0, written.at(-2) ?? 0];
    expect(last).toBeGreaterThan(20_000);
    expect(last + (last - previous)).toBeLessThanOrEqual(GRAPHQL_MAX_OUTPUT_BYTES);
    expect(new Set(sizes.slice(written.length))).toEqual(new Set(["graphql-form"]));
  });

  // JSON writes 1e20 with 21 digits, so the variables alone can outgrow the limit.
  it("the variables count too", () => {
    const query = `query($o: IssueOrder) ${own("issues(first: 1, orderBy: $o) { totalCount }")}`;
    const numbers = (count: number) => `{"query":${JSON.stringify(query)},"variables":{"o":[${Array(count).fill("1e20").join()}]}}`;
    expect(send(numbers(2800))).toBeTypeOf("object");
    expect(send(numbers(3100))).toBe("graphql-form");
  });

  it.each(["first", "last"])("`%s` is a whole number from 1 to 100, wherever it comes from", (name) => {
    const list = (value: string, head = "", variables?: object) => send({ query: `${head}${own(`pullRequests(${name}: ${value}) { nodes { number } }`)}`, variables });
    expect(list("100")).toBeTypeOf("object");
    expect(list("$n", "query($n: Int) ", { n: 100 })).toBeTypeOf("object");
    for (const value of ["101", "0", "-1", '"5"', "1.5", "null", "[1]", "1e1"]) expect(list(value), value).toBe("graphql-form");
    for (const n of [101, 0, -1, "5", 1.5, null, [1]]) expect(list("$n", "query($n: Int) ", { n }), String(n)).toBe("graphql-form");
    expect(list("$n", "query($n: Int = 101) ")).toBe("graphql-form");
    expect(list("$n", "query($n: Int) ")).toBe("graphql-form");
  });
});

const commands = Object.entries(FIXTURE.captures);
const jsonFields = Object.entries(FIXTURE.jsonFields).flatMap(([command, fields]) => Object.entries(fields).map(([field, c]) => ({ command, field, requests: c.requests })));
const asksForCards = (request: Captured) => /\bprojectItems\b/.test(request.query);

describe("every query the pinned gh sends for the commands of the prompt", () => {
  it("the fixture has every form of every command", () => {
    expect(commands.map(([name]) => name).join(" ")).toBe(
      "issue-list issue-list-all issue-list-assignee issue-list-author issue-list-many issue-list-repo-flag issue-view-comments issue-view-many " +
        "issue-view-number issue-view-repo-flag issue-view-url pr-checkout-branch pr-checkout-number pr-checkout-repo-flag pr-checkout-url pr-checks-branch " +
        "pr-checks-current-branch pr-checks-many pr-checks-number pr-checks-repo-flag pr-checks-url pr-create pr-create-repo-flag pr-diff-branch pr-diff-number " +
        "pr-diff-repo-flag pr-diff-url pr-list pr-list-all pr-list-base pr-list-head pr-list-many pr-list-repo-flag pr-view-branch pr-view-comments " +
        "pr-view-current-branch pr-view-many pr-view-number pr-view-repo-flag pr-view-url repo-clone-name repo-clone-url repo-view repo-view-name repo-view-url",
    );
  });

  it.each(commands)("%s", (_name, { requests }) => {
    expect(requests.length).toBeGreaterThan(0);
    for (const request of requests) {
      if (asksForCards(request)) expect(send(request)).toBe("graphql-projects");
      else expect(send(request), request.query).toBeTypeOf("object");
    }
  });

  it("stays under half the token limit, so a longer query of a later gh fails here first", () => {
    const all = [...commands.flatMap(([, c]) => c.requests), ...jsonFields.flatMap((f) => f.requests)];
    expect(all.length).toBeGreaterThan(100);
    for (const { query } of all) expect(() => parse(query, { maxTokens: GRAPHQL_MAX_TOKENS / 2 }), query.slice(0, 80)).not.toThrow();
  });
});

// Each `--json` field of gh is here once: a new one fails until somebody decides about it.
const REFUSED_JSON: Record<string, Record<string, string>> = {
  "issue view": { closedByPullRequestsReferences: "graphql-field", projectCards: "graphql-field", projectItems: "graphql-projects" },
  "pr view": { closingIssuesReferences: "graphql-field", commits: "graphql-field", projectItems: "graphql-projects" },
  "repo view": Object.fromEntries(
    (
      "assignableUsers codeOfConduct contactLinks fundingLinks issueTemplates languages mentionableUsers openGraphImageUrl projects projectsV2 pullRequestTemplates repositoryTopics " +
      "securityPolicyUrl templateRepository viewerCanAdminister viewerDefaultCommitEmail viewerDefaultMergeMethod viewerHasStarred viewerPossibleCommitEmails viewerSubscription watchers"
    )
      .split(" ")
      .map((field) => [field, "graphql-field"]),
  ),
};
const ALLOWED_JSON: Record<string, string> = {
  "issue view":
    "assignees author blockedBy blocking body closed closedAt comments createdAt id isPinned issueType labels milestone number parent reactionGroups state stateReason subIssues subIssuesSummary title updatedAt url",
  "pr view":
    "additions assignees author autoMergeRequest baseRefName baseRefOid body changedFiles closed closedAt comments createdAt deletions files fullDatabaseId headRefName headRefOid headRepository " +
    "headRepositoryOwner id isCrossRepository isDraft labels latestReviews maintainerCanModify mergeCommit mergeStateStatus mergeable mergedAt mergedBy milestone number potentialMergeCommit projectCards " +
    "reactionGroups reviewDecision reviewRequests reviews state statusCheckRollup title updatedAt url",
  "repo view":
    "archivedAt createdAt defaultBranchRef deleteBranchOnMerge description diskUsage forkCount hasDiscussionsEnabled hasIssuesEnabled hasProjectsEnabled hasWikiEnabled homepageUrl id isArchived " +
    "isBlankIssuesEnabled isEmpty isFork isInOrganization isMirror isPrivate isSecurityPolicyEnabled isTemplate isUserConfigurationRepository issues labels latestRelease licenseInfo mergeCommitAllowed " +
    "milestones mirrorUrl name nameWithOwner owner parent primaryLanguage pullRequests pushedAt rebaseMergeAllowed squashMergeAllowed sshUrl stargazerCount updatedAt url usesCustomOpenGraphImage " +
    "viewerPermission visibility",
};

describe("`--json`", () => {
  it.each(Object.keys(FIXTURE.jsonFields))("every field of `gh %s` is decided", (command) => {
    const decided = [...ALLOWED_JSON[command].split(" "), ...Object.keys(REFUSED_JSON[command])];
    expect(decided.sort()).toEqual(Object.keys(FIXTURE.jsonFields[command]).sort());
  });

  it.each(jsonFields)("$command --json $field", ({ command, field, requests }) => {
    expect(requests.length).toBeGreaterThan(0);
    const refusals = requests.map((request) => send(request)).filter((read) => typeof read === "string");
    expect([...new Set(refusals)]).toEqual([REFUSED_JSON[command]?.[field]].filter(Boolean));
  });
});

describe("what is left out", () => {
  const issue = (inner: string) => own(`issue(number: 1) { ${inner} }`);
  const issueOut = (inner: string) => ownOut(`issue(number: 1) { ${inner} }`);

  it("the counts of sub-issues, under any alias and in any fragment", () => {
    expect(passed({ query: issue("number a: subIssuesSummary { total } subIssues(first: 5) { x: totalCount ... { totalCount number: nodes { number } } }") })).toBe(
      flat(issueOut("number subIssues(first: 5) { ... { number: nodes { number } } }")),
    );
    const named = `query Q ${issue("...f")} fragment f on Issue { number subIssuesSummary { total } subIssues(first: 1) { ...g } } fragment g on IssueConnection { totalCount nodes { id } }`;
    expect(passed({ query: named })).toBe(flat(`query Q ${issueOut("... on Issue { number subIssues(first: 1) { ... on IssueConnection { nodes { id } } } }")}`));
    for (const { command, field, requests } of jsonFields) {
      if (command === "issue view" && field.startsWith("subIssues")) expect(requests.map((r) => passed(r)).join()).not.toMatch(/subIssuesSummary|totalCount/);
    }
  });

  it("the counts of blocking links stay", () => {
    expect(passed({ query: issue("blockedBy(first: 1) { totalCount } blocking(first: 1) { totalCount }") })).toBe(flat(issueOut("blockedBy(first: 1) { totalCount } blocking(first: 1) { totalCount }")));
  });

  it("the email of the person who set auto-merge", () => {
    expect(passed({ query: own("pullRequest(number: 1) { autoMergeRequest { e: authorEmail mergeMethod } }") })).toBe(flat(ownOut("pullRequest(number: 1) { autoMergeRequest { mergeMethod } }")));
  });

  it("a selection with nothing left refuses the request, and nothing is put in its place", () => {
    for (const query of [issue("subIssuesSummary { total }"), issue("number subIssues(first: 1) { totalCount }"), own("pullRequest(number: 1) { number autoMergeRequest { authorEmail } }"), issue("number ... { subIssuesSummary { total } }")]) {
      expect(send({ query }), query).toBe("graphql-field");
    }
  });

  it("no captured query leaves with an email, a node id field or a fragment of its own", () => {
    for (const request of [...commands.flatMap(([, c]) => c.requests), ...jsonFields.flatMap((f) => f.requests)]) {
      const read = send(request);
      if (typeof read !== "string") expect(JSON.stringify(read)).not.toMatch(/email|pullRequestId|\bfragment \w+ on|node\(id/i);
    }
  });
});

describe("project cards", () => {
  const cards = "projectItems(first: 1) { nodes { id project { title } } }";
  it.each(["issue", "pullRequest"])("are refused with their own subreason under an own %s, by alias and in a fragment too", (item) => {
    expect(send({ query: own(`${item}(number: 1) { number ${cards} }`) })).toBe("graphql-projects");
    expect(send({ query: own(`${item}(number: 1) { x: ${cards} }`) })).toBe("graphql-projects");
    const type = item === "issue" ? "Issue" : "PullRequest";
    expect(send({ query: `query ${own(`${item}(number: 1) { ...f }`)} fragment f on ${type} { ${cards} }` })).toBe("graphql-projects");
  });

  it("any other refusal wins, before or after them", () => {
    expect(send({ query: own(`pullRequest(number: 1) { ${cards} body2 }`) })).toBe("graphql-field");
    expect(send({ query: own(`pullRequest(number: 1) { body2 ${cards} }`) })).toBe("graphql-field");
    expect(send({ query: `{ a: repository(owner: "example-owner", name: "example-repo") { issue(number: 1) { ${cards} } } b: repository(owner: "x", name: "y") { id } }` })).toBe("graphql-repository");
  });
});

describe("linked items", () => {
  const LINKED = "id number title url state repository { nameWithOwner }";

  it("give their reference, and `id` stays GitHub's own", () => {
    const inner = `issue(number: 1) { parent { ${LINKED} } subIssues(first: 1) { nodes { ${LINKED} } } blockedBy(first: 1) { nodes { ${LINKED} } } }`;
    expect(passed({ query: own(inner) })).toBe(flat(ownOut(inner)));
  });

  // Guard 1, row 5.
  it.each(["body", "author { login }", "comments(first: 1) { nodes { body } }", "labels(first: 1) { nodes { name } }", "parent { id }", "subIssues(first: 1) { nodes { id } }", "repository { description }", "projectItems(first: 1) { nodes { id } }"])(
    "`%s` of one is refused, in a fragment on its type too",
    (field) => {
      expect(send({ query: own(`issue(number: 1) { parent { ${field} } }`) })).toBe("graphql-repository");
      expect(send({ query: own(`issue(number: 1) { subIssues(first: 1) { nodes { ... on Issue { ${field} } } } }`) })).toBe("graphql-repository");
    },
  );

  it("one fragment is good for an own issue and refused for its parent", () => {
    const fragment = "fragment f on Issue { number body }";
    expect(send({ query: `query ${own("issue(number: 1) { ...f }")} ${fragment}` })).toBeTypeOf("object");
    expect(send({ query: `query ${own("issue(number: 1) { parent { ...f } }")} ${fragment}` })).toBe("graphql-repository");
  });

  it("another type of item in place of a linked one is refused as one", () => {
    expect(send({ query: own("issue(number: 1) { parent { ... on PullRequest { number } } }") })).toBe("graphql-repository");
  });

  // CLO part 3, point d.
  it("the owner of the repository a pull request comes from gives id, login and name", () => {
    const head = (inner: string) => own(`pullRequest(number: 1) { headRepositoryOwner { ${inner} } }`);
    expect(passed({ query: head("id login ... on User { name }") })).toBe(ownOut("pullRequest(number: 1) { headRepositoryOwner { id login ... on User { name } } }"));
    for (const inner of ["... on User { databaseId }", "... on User { id }", "name", "url", "... on Organization { name }"]) expect(send({ query: head(inner) }), inner).toBe("graphql-repository");
  });

  it("a repository that an own one points to gives no more than gh asks for", () => {
    for (const field of ["description", "issues(first: 1) { nodes { title } }", "pullRequest(number: 1) { title }", "owner { login }", "parent { id }"]) {
      expect(send({ query: own(`pullRequest(number: 1) { headRepository { ${field} } }`) }), field).toBe("graphql-repository");
    }
    for (const field of ["issues(first: 1) { totalCount }", "pullRequest(number: 1) { title }", "parent { id }", "homepageUrl", "isPrivate"]) {
      expect(send({ query: own(`parent { ${field} }`) }), field).toBe("graphql-repository");
    }
  });
});

describe("the table itself", () => {
  const OWN_TYPES = /^(Repository|Issue|PullRequest|IssueOrPullRequest|IssueConnection|PullRequestConnection)(:|$)/;

  // Guard 1, row 9.
  it("only these links lead to an own repository, issue or pull request", () => {
    const links: string[] = [];
    for (const [name, { fields, conditions }] of GRAPHQL_KINDS) {
      const targets: [string, string | undefined][] = [...[...fields].map(([field, { to }]): [string, string | undefined] => [field, to]), ...[...conditions].filter(([, to]) => to !== name).map(([type, to]): [string, string] => [`... on ${type}`, to])];
      for (const [by, to] of targets) {
        if (to === undefined) continue;
        const kind = GRAPHQL_KINDS.get(to);
        expect(kind, `${name}.${by}`).toBeDefined();
        if (OWN_TYPES.test(to) && kind?.linked === false) links.push(`${name}.${by}`);
      }
    }
    expect(links.sort()).toEqual(
      [
        "IssueConnection.nodes",
        "IssueOrPullRequest.... on Issue",
        "IssueOrPullRequest.... on PullRequest",
        "Node.... on Issue",
        "Node.... on PullRequest",
        "PullRequestConnection.nodes",
        "Query.repository",
        "Repository.issue",
        "Repository.issueOrPullRequest",
        "Repository.issues",
        "Repository.pullRequest",
        "Repository.pullRequests",
      ].sort(),
    );
  });

  it("nothing leads from a linked kind to a kind with more than names in it", () => {
    const reached = [...GRAPHQL_KINDS].filter(([, kind]) => kind.linked).flatMap(([, { fields, conditions }]) => [...[...fields.values()].map(({ to }) => to), ...conditions.values()]);
    const open = reached.filter((to) => to !== undefined && !GRAPHQL_KINDS.get(to)?.linked);
    expect([...new Set(open)]).toEqual(["Ref"]);
    expect([...(GRAPHQL_KINDS.get("Ref")?.fields.keys() ?? [])]).toEqual(["name"]);
  });

  it("only these lead to all that is given of a person", () => {
    const links = [...GRAPHQL_KINDS].flatMap(([name, { fields, conditions }]) => [...[...fields].map(([field, { to }]) => [field, to]), ...[...conditions].map(([type, to]) => [`... on ${type}`, to])].filter(([, to]) => to === "User" && name !== "User").map(([by]) => `${name}.${by}`));
    expect(links.sort()).toEqual(["Actor.... on User", "RequestedReviewer.... on User", "UserConnection.nodes"]);
  });

  it("`__type` answers about three types", () => {
    expect([...SCHEMA_TYPES]).toEqual(["PullRequest", "StatusCheckRollupContextConnection", "WorkflowRun"]);
  });

  // Guard 1, row 15.
  it("the only field for an email is the one that is left out", () => {
    const emails = [...GRAPHQL_KINDS].flatMap(([name, { fields }]) => [...fields].filter(([field]) => /e-?mail/i.test(field)).map(([field, { rule }]) => `${name}.${field} ${rule}`));
    expect(emails).toEqual(["AutoMergeRequest.authorEmail drop"]);
  });

  it("every `id` of an own issue or pull request is its address", () => {
    for (const name of ["Issue", "PullRequest"]) expect(GRAPHQL_KINDS.get(name)?.fields.get("id")).toEqual({ rule: "address" });
  });

  it("has no entry that no query of gh uses", () => {
    const usedEntries = new Set<string>();
    const usedArguments = new Set<string>();
    const visit = (set: SelectionSetNode, name: string, fragments: Map<string, FragmentDefinitionNode>): void => {
      const kind = GRAPHQL_KINDS.get(name);
      for (const node of set.selections) {
        if (node.kind === "Field") {
          const entry = kind?.fields.get(node.name.value);
          if (entry === undefined) continue;
          usedEntries.add(`${name}.${node.name.value}`);
          if (entry.rule === undefined) for (const argument of node.arguments ?? []) usedArguments.add(argument.name.value);
          if (entry.to !== undefined && node.selectionSet) visit(node.selectionSet, entry.to, fragments);
        } else {
          const fragment = node.kind === "InlineFragment" ? node : fragments.get(node.name.value);
          const type = fragment?.typeCondition?.name.value ?? "";
          const to = kind?.conditions.get(type);
          if (fragment === undefined || to === undefined) continue;
          if (to !== name) usedEntries.add(`${name}.... on ${type}`);
          visit(fragment.selectionSet, to, fragments);
        }
      }
    };
    for (const { query } of [...commands.flatMap(([, c]) => c.requests), ...jsonFields.flatMap((f) => f.requests)]) {
      const { definitions } = parse(query);
      const fragments = new Map(definitions.flatMap((d) => (d.kind === "FragmentDefinition" ? [[d.name.value, d] as const] : [])));
      for (const d of definitions) if (d.kind === "OperationDefinition") visit(d.selectionSet, ROOT_KIND, fragments);
    }
    const entries = [...GRAPHQL_KINDS].flatMap(([name, { fields, conditions }]) => [...[...fields.keys()].map((field) => `${name}.${field}`), ...[...conditions].filter(([, to]) => to !== name).map(([type]) => `${name}.... on ${type}`)]);
    // These two are there to be refused with the text on filters. Only the refused commands send them.
    expect(entries.filter((entry) => !usedEntries.has(entry))).toEqual(["Query.search", "Repository.milestone"]);
    expect([...PLAIN_ARGUMENTS].filter((name) => !usedArguments.has(name))).toEqual([]);
  });
});
