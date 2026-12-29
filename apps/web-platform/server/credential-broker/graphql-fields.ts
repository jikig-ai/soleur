/**
 * The field table of the GraphQL read check (#14892 PR 4; CLO part 3, CTO finding 4). `graphql-read.ts` refuses everything that is
 * not in it, so the table alone decides what a query can reach. It starts from the queries that the pinned gh sends
 * (`test/credential-broker/fixtures/gh-queries.json`), not from GitHub's documentation, and a test fails on an entry that none of
 * them uses.
 *
 * - An own kind is reached only from an own repository or from the address of an own issue or pull request.
 * - A `linked` kind is an item or a repository that an own item points to, also when it is an own one. Nothing leads on from it.
 * - No kind has an `email` field.
 */

/** How a field is written, when it is not simply copied. `drop`: left out. `projects`: refused with its own text. */
export type FieldRule = "repository" | "node" | "type" | "search" | "address" | "required" | "drop" | "projects";

export interface GraphqlField {
  /** The kind its selection is read in; absent on a field without one. */
  readonly to?: string;
  readonly rule?: FieldRule;
}

export interface GraphqlKind {
  readonly linked: boolean;
  readonly fields: ReadonlyMap<string, GraphqlField>;
  /** Each type condition a fragment may have here, with the kind it leads to. */
  readonly conditions: ReadonlyMap<string, string>;
}

/** The arguments that are copied as they are. `owner`, `name`, `id` and `pullRequestId` belong to the field rules. */
export const PLAIN_ARGUMENTS: ReadonlySet<string> = new Set(["number", "first", "last", "after", "states", "orderBy", "headRefName", "includeDeprecated"]);

/** What `__type(name:)` may ask about: gh looks up which fields GitHub's schema has. */
export const SCHEMA_TYPES: ReadonlySet<string> = new Set(["PullRequest", "StatusCheckRollupContextConnection", "WorkflowRun"]);

interface KindShape {
  /** Fields without a selection, separated by blanks. */
  plain?: string;
  /** Fields that lead to another kind. */
  to?: Record<string, string>;
  rules?: Record<string, GraphqlField>;
  /** Other type conditions than the kind's own type. */
  on?: Record<string, string>;
  linked?: true;
}

/** `name` is `<GitHub type>` or `<GitHub type>:<variant>`: the part before the colon is the kind's own type condition. */
function kind(name: string, shape: KindShape): [string, GraphqlKind] {
  const fields = new Map<string, GraphqlField>();
  for (const field of shape.plain?.split(" ") ?? []) fields.set(field, {});
  for (const [field, to] of Object.entries(shape.to ?? {})) fields.set(field, { to });
  for (const [field, rule] of Object.entries(shape.rules ?? {})) fields.set(field, rule);
  return [name, { linked: shape.linked === true, fields, conditions: new Map([[name.split(":")[0] ?? "", name], ...Object.entries(shape.on ?? {})]) }];
}

export const ROOT_KIND = "Query";

export const GRAPHQL_KINDS: ReadonlyMap<string, GraphqlKind> = new Map([
  kind(ROOT_KIND, {
    rules: {
      repository: { to: "Repository", rule: "repository" },
      node: { to: "Node", rule: "node" },
      __type: { to: "__Type", rule: "type" },
      search: { rule: "search" },
    },
  }),
  kind("__Type", { to: { fields: "__Field" } }),
  kind("__Field", { plain: "name" }),
  kind("Node", { on: { PullRequest: "PullRequest" } }),

  kind("Repository", { to: { pullRequest: "PullRequest", pullRequests: "PullRequestConnection", defaultBranchRef: "Ref" } }),
  kind("Ref", { plain: "name" }),
  kind("PageInfo", { plain: "hasNextPage endCursor" }),
  kind("Actor", { plain: "id login name", on: { User: "Actor" } }),

  kind("PullRequestConnection", { to: { nodes: "PullRequest" } }),
  kind("PullRequest", {
    plain: "number state headRefName baseRefName isCrossRepository",
    to: { headRepositoryOwner: "Actor", commits: "PullRequestCommitConnection" },
    rules: { id: { rule: "address" }, projectItems: { rule: "projects" } },
  }),
  kind("PullRequestCommitConnection", { to: { nodes: "PullRequestCommit" } }),
  kind("PullRequestCommit", { to: { commit: "Commit:checks" } }),
  kind("Commit:checks", { to: { statusCheckRollup: "StatusCheckRollup" } }),
  kind("StatusCheckRollup", { to: { contexts: "StatusCheckRollupContextConnection" } }),
  kind("StatusCheckRollupContextConnection", { to: { nodes: "StatusCheckRollupContext", pageInfo: "PageInfo" } }),
  kind("StatusCheckRollupContext", { plain: "__typename", on: { StatusContext: "StatusContext", CheckRun: "CheckRun" } }),
  kind("StatusContext", { plain: "context state targetUrl createdAt description", rules: { isRequired: { rule: "required" } } }),
  kind("CheckRun", {
    plain: "name status conclusion startedAt completedAt detailsUrl",
    to: { checkSuite: "CheckSuite" },
    rules: { isRequired: { rule: "required" } },
  }),
  kind("CheckSuite", { to: { workflowRun: "WorkflowRun" } }),
  kind("WorkflowRun", { plain: "event", to: { workflow: "Workflow" } }),
  kind("Workflow", { plain: "name" }),
]);
