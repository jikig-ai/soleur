// The local GitHub stub of capture-gh-queries.sh. It listens on a Unix socket, answers each GraphQL request with synthetic
// values in the shape the query asks for, and appends the request body to a file. Item 2 has more than one page.
// Usage: node gh-query-stub.mjs <socket> <requests-file>
import { appendFileSync } from "node:fs";
import { createServer } from "node:http";
import { parse } from "graphql";

const [socket, requests] = process.argv.slice(2);
const REPO = "https://github.com/example-owner/example-repo";
const DATE = "2026-01-02T03:04:05Z";
const LEAVES = {
  databaseId: 1, issueCount: 1, additions: 1, deletions: 1, changedFiles: 1, totalCount: 1, total: 1, completed: 1,
  percentCompleted: 100, count: 1, checkRunCount: 1, statusContextCount: 1, size: 1, forkCount: 1, stargazerCount: 1,
  diskUsage: 1, viewerCanAdminister: false, viewerHasStarred: false, usesCustomOpenGraphImage: false, closed: false,
  maintainerCanModify: true, mergeCommitAllowed: true, squashMergeAllowed: true, rebaseMergeAllowed: true,
  hasIssuesEnabled: true, deleteBranchOnMerge: true, includesCreatedEdit: false, viewerDidAuthor: false,
  name: "example-repo", login: "example-owner", nameWithOwner: "example-owner/example-repo", state: "OPEN",
  headRefName: "feature", baseRefName: "main", viewerPermission: "WRITE", visibility: "PUBLIC",
  headRefOid: "0".repeat(40), oid: "0".repeat(40), viewerPossibleCommitEmails: [], conclusion: "SUCCESS", status: "COMPLETED",
};

function leaf(name, { item, kind }) {
  // PR 4's hook will ask GitHub for the address under the name `id`, so gh sends the address back on later pages.
  if (name === "id" || name === "url") return `${REPO}/${kind}/${item}`;
  if (name === "number") return item;
  if (Object.hasOwn(LEAVES, name)) return LEAVES[name];
  if (/^(is|has)[A-Z]/.test(name)) return false;
  if (/(At|On|Date)$/.test(name)) return DATE;
  return name;
}

const LISTS = /^(nodes|edges|reactionGroups|contactLinks|fundingLinks|\w+Templates|\w+CountsByState)$/;

function answer(selectionSet, ctx, typeName) {
  const out = {};
  // Of several type conditions, only the last one is answered.
  const branch = selectionSet.selections.findLast((node) => node.kind === "InlineFragment");
  for (const node of selectionSet.selections) {
    if (node.kind === "InlineFragment") {
      if (node !== branch) continue;
      typeName = node.typeCondition.name.value;
      Object.assign(out, answer(node.selectionSet, ctx, typeName));
    } else if (node.kind === "FragmentSpread") {
      Object.assign(out, answer(ctx.fragments[node.name.value].selectionSet, ctx, typeName));
    } else {
      const field = node.name.value;
      out[node.alias?.value ?? field] = value(field, node.selectionSet, ctx);
    }
  }
  if ("__typename" in out) out.__typename = typeName ?? "Synthetic";
  return out;
}

function value(field, selectionSet, ctx) {
  // What gh looks for on github.com: three fields, and a kind of search.
  if (field === "__type" && selectionSet.selections.some((node) => node.name?.value === "enumValues")) return { enumValues: [{ name: "ISSUE_ADVANCED" }] };
  if (field === "__type") return { fields: ["isInMergeQueue", "checkRunCount", "event"].map((name) => ({ name })) };
  if (field === "pageInfo") return { hasNextPage: ctx.more, endCursor: "synthetic-cursor" };
  if (field === "defaultBranchRef") return { name: "main" };
  if (!selectionSet) return leaf(field, ctx);
  const inner = answer(selectionSet, /^(issue|issues|issueOrPullRequest)$/.test(field) ? { ...ctx, kind: "issues" } : ctx);
  return LISTS.test(field) ? [inner] : inner;
}

function graphql({ query, variables }) {
  const { definitions } = parse(query);
  const operation = definitions.find((d) => d.kind === "OperationDefinition");
  if (operation.operation !== "query") return { errors: [{ message: "synthetic refusal of a write" }] };
  const fragments = Object.fromEntries(definitions.filter((d) => d.kind === "FragmentDefinition").map((d) => [d.name.value, d]));
  const vars = variables ?? {};
  const long = [vars.number, vars.pr_number].includes(2) || vars.limit >= 100;
  const more = long && !vars.endCursor;
  return { data: answer(operation.selectionSet, { fragments, more, item: long ? 2 : 1, kind: "pull" }) };
}

createServer(async (req, res) => {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  if (req.url !== "/graphql") {
    // The only REST answer that matters is the diff.
    res.end(req.headers.accept?.includes("diff") ? "diff --git a/a b/a\n" : "{}");
    return;
  }
  const body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
  appendFileSync(requests, `${JSON.stringify(body)}\n`);
  res.setHeader("content-type", "application/json");
  res.end(JSON.stringify(graphql(body)));
}).listen(socket);
