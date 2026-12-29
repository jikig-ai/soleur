/**
 * The field table of the GraphQL read check (#14892 PR 4; CLO part 3, CTO finding 4). `graphql-read.ts` refuses everything that is
 * not in it, so the table alone decides what a query can reach. It starts from the queries that the pinned gh sends
 * (`test/credential-broker/fixtures/gh-queries.json`), not from GitHub's documentation, and a test fails on an entry that none of
 * them uses.
 *
 * - An own kind is reached only from an own repository or from the address of an own issue or pull request.
 * - A `linked` kind is what an own item points to: an item, a repository or its owner, also when it is an own one. It leads only to
 *   other linked kinds, and to the name of a branch.
 * - No kind has an `email` field.
 */

/** How a field is written, when it is not simply copied. `drop`: left out. `projects` and `search`: refused, each with its own text. */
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
export const PLAIN_ARGUMENTS: ReadonlySet<string> = new Set(["number", "first", "last", "after", "states", "orderBy", "filterBy", "headRefName", "baseRefName", "includeDeprecated"]);

/** What `__type(name:)` may ask about: gh looks up which fields GitHub's schema has. */
export const SCHEMA_TYPES: ReadonlySet<string> = new Set(["PullRequest", "StatusCheckRollupContextConnection", "WorkflowRun"]);

/** gh asks which kinds of search there are before each filtered list, so the question is refused as the search itself is. */
export const SEARCH_TYPE = "SearchType";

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
  kind("Node", { on: { Issue: "Issue", PullRequest: "PullRequest" } }),

  // ── own kinds ──
  kind("Repository", {
    plain:
      "id databaseId name nameWithOwner description url sshUrl homepageUrl mirrorUrl visibility viewerPermission createdAt updatedAt pushedAt archivedAt " +
      "diskUsage forkCount stargazerCount deleteBranchOnMerge mergeCommitAllowed rebaseMergeAllowed squashMergeAllowed usesCustomOpenGraphImage " +
      "hasDiscussionsEnabled hasIssuesEnabled hasProjectsEnabled hasWikiEnabled isArchived isBlankIssuesEnabled isEmpty isFork isInOrganization isMirror " +
      "isPrivate isSecurityPolicyEnabled isTemplate isUserConfigurationRepository",
    to: {
      issue: "Issue",
      issues: "IssueConnection",
      issueOrPullRequest: "IssueOrPullRequest",
      pullRequest: "PullRequest",
      pullRequests: "PullRequestConnection",
      defaultBranchRef: "Ref",
      owner: "RepositoryOwner",
      parent: "Repository:parent",
      labels: "LabelConnection",
      milestones: "MilestoneConnection",
      latestRelease: "Release",
      licenseInfo: "License",
      primaryLanguage: "Language",
    },
    // Only `gh issue list --milestone <number>` asks for it, to search by the title.
    rules: { milestone: { rule: "search" } },
  }),
  kind("IssueOrPullRequest", { plain: "__typename", on: { Issue: "Issue", PullRequest: "PullRequest" } }),
  kind("IssueConnection", { plain: "totalCount", to: { nodes: "Issue", pageInfo: "PageInfo" } }),
  kind("Issue", {
    plain: "number title body url state stateReason createdAt updatedAt closed closedAt isPinned",
    to: {
      author: "Actor",
      assignees: "UserConnection",
      labels: "LabelConnection",
      milestone: "Milestone",
      issueType: "IssueType",
      reactionGroups: "ReactionGroup",
      comments: "IssueCommentConnection",
      parent: "Issue:linked",
      subIssues: "IssueConnection:subIssues",
      blockedBy: "IssueConnection:linked",
      blocking: "IssueConnection:linked",
    },
    rules: { id: { rule: "address" }, subIssuesSummary: { rule: "drop" }, projectItems: { rule: "projects" } },
  }),
  kind("PullRequestConnection", { plain: "totalCount", to: { nodes: "PullRequest", pageInfo: "PageInfo" } }),
  kind("PullRequest", {
    plain:
      "number title body url state isDraft createdAt updatedAt closed closedAt mergedAt fullDatabaseId additions deletions changedFiles headRefName headRefOid " +
      "baseRefName baseRefOid isCrossRepository maintainerCanModify mergeable mergeStateStatus reviewDecision",
    to: {
      author: "Actor",
      assignees: "UserConnection",
      labels: "LabelConnection",
      milestone: "Milestone",
      reactionGroups: "ReactionGroup",
      comments: "IssueCommentConnection",
      reviews: "PullRequestReviewConnection",
      latestReviews: "PullRequestReviewConnection",
      reviewRequests: "ReviewRequestConnection",
      files: "PullRequestChangedFileConnection",
      commits: "PullRequestCommitConnection",
      mergeCommit: "Commit:oid",
      potentialMergeCommit: "Commit:oid",
      mergedBy: "Actor",
      autoMergeRequest: "AutoMergeRequest",
      headRepository: "Repository:head",
      headRepositoryOwner: "RepositoryOwner:head",
    },
    rules: { id: { rule: "address" }, projectItems: { rule: "projects" } },
  }),

  // ── what an own item points to. The kinds hold what gh asks for and nothing more ──
  kind("Issue:linked", { linked: true, plain: "id number title url state", to: { repository: "Repository:linked" } }),
  kind("IssueConnection:linked", { linked: true, plain: "totalCount", to: { nodes: "Issue:linked" } }),
  // GitHub counts private sub-issues too, so the count is left out.
  kind("IssueConnection:subIssues", { linked: true, to: { nodes: "Issue:linked" }, rules: { totalCount: { rule: "drop" } } }),
  kind("Repository:linked", { linked: true, plain: "nameWithOwner" }),
  kind("Repository:head", { linked: true, plain: "id name nameWithOwner" }),
  // The CLO allowed these three fields and no other: nobody measured what GitHub gives here for a hidden repository.
  kind("RepositoryOwner:head", { linked: true, plain: "id login", on: { User: "User:head" } }),
  kind("User:head", { linked: true, plain: "name" }),
  // `gh repo clone` of a fork asks for the settings of its parent.
  kind("Repository:parent", {
    linked: true,
    plain: "id databaseId name sshUrl description hasIssuesEnabled hasWikiEnabled viewerPermission",
    to: { owner: "RepositoryOwner:linked", defaultBranchRef: "Ref" },
  }),
  kind("RepositoryOwner:linked", { linked: true, plain: "id login" }),

  // ── people ──
  kind("Actor", { plain: "login", on: { User: "User" } }),
  kind("RepositoryOwner", { plain: "id login" }),
  kind("User", { plain: "id databaseId login name" }),
  kind("UserConnection", { plain: "totalCount", to: { nodes: "User" } }),
  kind("ReviewRequestConnection", { to: { nodes: "ReviewRequest" } }),
  kind("ReviewRequest", { to: { requestedReviewer: "RequestedReviewer" } }),
  kind("RequestedReviewer", { plain: "__typename", on: { User: "User", Bot: "Bot", Team: "Team" } }),
  kind("Bot", { plain: "login" }),
  kind("Team", { plain: "name slug", to: { organization: "Organization" } }),
  kind("Organization", { plain: "login" }),

  // ── parts of own items ──
  kind("PageInfo", { plain: "hasNextPage endCursor" }),
  kind("Ref", { plain: "name" }),
  kind("Release", { plain: "name tagName publishedAt url" }),
  kind("License", { plain: "key name nickname" }),
  kind("Language", { plain: "name" }),
  kind("LabelConnection", { plain: "totalCount", to: { nodes: "Label" } }),
  kind("Label", { plain: "id name description color" }),
  kind("MilestoneConnection", { to: { nodes: "Milestone" } }),
  kind("Milestone", { plain: "number title description dueOn" }),
  kind("IssueType", { plain: "id name description color" }),
  kind("ReactionGroup", { plain: "content", to: { users: "ReactingUserConnection" } }),
  kind("ReactingUserConnection", { plain: "totalCount" }),
  kind("IssueCommentConnection", { plain: "totalCount", to: { nodes: "IssueComment", pageInfo: "PageInfo" } }),
  kind("IssueComment", {
    plain: "id authorAssociation body createdAt includesCreatedEdit isMinimized minimizedReason url viewerDidAuthor",
    to: { author: "Actor", reactionGroups: "ReactionGroup" },
  }),
  kind("PullRequestReviewConnection", { plain: "totalCount", to: { nodes: "PullRequestReview", pageInfo: "PageInfo" } }),
  kind("PullRequestReview", {
    plain: "id authorAssociation body submittedAt includesCreatedEdit state url",
    to: { author: "Actor", commit: "Commit:oid", reactionGroups: "ReactionGroup" },
  }),
  kind("PullRequestChangedFileConnection", { to: { nodes: "PullRequestChangedFile" } }),
  kind("PullRequestChangedFile", { plain: "path additions deletions changeType" }),
  // `authorEmail` is a person's address, so it is left out.
  kind("AutoMergeRequest", { plain: "commitBody commitHeadline mergeMethod enabledAt", to: { enabledBy: "Actor" }, rules: { authorEmail: { rule: "drop" } } }),
  kind("Commit:oid", { plain: "oid" }),

  // ── the checks of a pull request ──
  kind("PullRequestCommitConnection", { plain: "totalCount", to: { nodes: "PullRequestCommit" } }),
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
