/** #14892: the session rows' GraphQL stub. It must see each property that a row relies on it to check, or the row proves nothing. */
import { describe, expect, it } from "vitest";
import { answerGraphql, Connection, NODE_ID, type GraphWorld } from "../infra/egress-chain/graphql-stub";

const issue = { __typename: "Issue", number: 1, title: "one", comments: new Connection([1, 2, 3].map((n) => ({ __typename: "IssueComment", body: `c${n}` }))) };
const WORLD: GraphWorld = {
  repositories: { "o/r": { __typename: "Repository", name: "r", issue: (a: Record<string, unknown>) => (a.number === 1 ? issue : null) } },
  byAddress: { "https://github.com/o/r/issues/1": issue },
};
const ask = (query: string, variables?: object, more: object = {}) => answerGraphql(JSON.stringify({ query, variables, ...more }), WORLD);
const REPO = 'repository(owner: "o", name: "r", followRenames: false)';

describe("answerGraphql", () => {
  it("answers fields, aliases, type conditions, variables, their defaults and pages", () => {
    const query = `query Q($n: Int!, $size: Int = 2, $after: String) { ${REPO} { name it: issue(number: $n) { ... on Issue { t: title id gone comments(first: $size, after: $after) { totalCount nodes { body } pageInfo { hasNextPage endCursor } } } ... on PullRequest { number } } } }`;
    const first = ask(query, { n: 1 });
    expect(first).toEqual({ problems: [], data: { repository: { name: "r", it: { t: "one", id: NODE_ID, gone: null, comments: { totalCount: 3, nodes: [{ body: "c1" }, { body: "c2" }], pageInfo: { hasNextPage: true, endCursor: "cursor-2" } } } } } });
    const next = ask(query, { n: 1, after: "cursor-2" });
    expect(next.data).toMatchObject({ repository: { it: { comments: { nodes: [{ body: "c3" }], pageInfo: { hasNextPage: false } } } } });
    expect(ask(query, { n: 9 }).data).toEqual({ repository: { name: "r", it: null } });
    expect(ask('{ node: resource(url: "https://github.com/o/r/issues/1") { ... on Issue { number } } }')).toEqual({ problems: [], data: { node: { number: 1 } } });
  });

  it.each([
    ["a node id in a variable", `query($x: String) { ${REPO} { name } }`, { x: NODE_ID }, {}],
    ["another repository", '{ repository(owner: "o", name: "other", followRenames: false) { name } }', {}, {}],
    ["an owner from a variable", 'query($o: String!) { repository(owner: $o, name: "r", followRenames: false) { name } }', { o: "o" }, {}],
    ["no followRenames", '{ repository(owner: "o", name: "r") { name } }', {}, {}],
    ["followRenames true", '{ repository(owner: "o", name: "r", followRenames: true) { name } }', {}, {}],
    ["another address", '{ resource(url: "https://github.com/o/other/issues/1") { url } }', {}, {}],
    ["node", '{ node(id: "x") { id } }', {}, {}],
    ["a search", '{ search(query: "x", type: ISSUE, first: 1) { issueCount } }', {}, {}],
    ["a named fragment", `query { ${REPO} { ...F } } fragment F on Repository { name }`, {}, {}],
    ["a mutation", 'mutation { closeIssue(input: { issueId: "x" }) { clientMutationId } }', {}, {}],
    ["an operation name", `{ ${REPO} { name } }`, {}, { operationName: "x" }],
  ])("reports %s", (_name, query, variables, more) => {
    expect(ask(query, variables, more).problems).not.toEqual([]);
  });

  it("reports a body that is no query", () => {
    expect(answerGraphql("not json", WORLD).problems).toEqual(["the body is not a query"]);
  });
});
