/**
 * The commit a workflow start's branch or tag points to now (#14595, ADR-309). The approval gate reads it for the card and
 * the handler reads it again before the start. It returns a commit or throws `WorkflowRefError`; it never guesses.
 *
 * What this does NOT claim: that GitHub runs this commit. GitHub reads the name itself when it starts the run.
 */
import { COMMIT_SHA_RE, TOOL_INPUT_CAPS, WorkflowRefError } from "./approval/canonical";
import { githubApiPost } from "./github-api";
import { underDeadline } from "./github-retry";

/** Covers the token mint, retries, the query and the body read together. */
export const WORKFLOW_REF_DEADLINE_MS = 10_000;

const REF_CAP = TOOL_INPUT_CAPS.mcp__soleur_platform__github_trigger_workflow.ref;
/** GitHub does not document how a start reads these forms, so they are refused even if such a branch exists. */
const NOT_A_SHORT_NAME_RE = /^(?:refs|heads|tags)\/|^[0-9a-f]{40}$/i;

const HEADS = "refs/heads/";
const TAGS = "refs/tags/";
const QUERY = `query WorkflowRef($owner: String!, $repo: String!, $branch: String!, $tag: String!) {
  repository(owner: $owner, name: $repo, followRenames: false) {
    branch: ref(qualifiedName: $branch) { prefix name target { __typename oid } }
    tag: ref(qualifiedName: $tag) { prefix name target { __typename oid ... on Tag { target { __typename oid } } } }
  }
}`;

interface GitObject {
  __typename?: unknown;
  oid?: unknown;
  target?: GitObject | null;
}
interface RefNode {
  prefix?: unknown;
  name?: unknown;
  target?: GitObject | null;
}
interface Answer {
  data?: { repository?: { branch?: RefNode | null; tag?: RefNode | null } | null } | null;
  errors?: unknown;
}

interface WorkflowRefArgs {
  installationId: number | null;
  owner: string;
  repo: string;
  /** Unchecked tool input: the gate calls this before the canonical parse. */
  ref: unknown;
  signal?: AbortSignal;
  deadlineMs?: number;
}

export async function resolveWorkflowRefCommit(a: WorkflowRefArgs): Promise<string> {
  const { ref, installationId } = a;
  if (typeof ref !== "string" || ref.length === 0 || ref.length > REF_CAP || NOT_A_SHORT_NAME_RE.test(ref)) {
    throw new WorkflowRefError({ code: "ref_not_found" });
  }
  if (installationId === null) throw new WorkflowRefError({ code: "no_installation" });

  const variables = { owner: a.owner, repo: a.repo, branch: HEADS + ref, tag: TAGS + ref };
  const read = await underDeadline(
    (signal) => githubApiPost<Answer>(installationId, "/graphql", { query: QUERY, variables }, "POST", { signal, scrub: true }),
    a.deadlineMs ?? WORKFLOW_REF_DEADLINE_MS,
    a.signal,
  );
  if (read.kind === "aborted") throw new WorkflowRefError({ code: "aborted" });
  if (read.kind === "timeout") throw new WorkflowRefError({ code: "github_timeout" });
  if (read.kind === "failed") throw transportFailure(read.error);
  return commitFrom(read.value, variables);
}

function transportFailure(err: unknown): WorkflowRefError {
  const { name, statusCode } = (err ?? {}) as { name?: unknown; statusCode?: unknown };
  return name === "GitHubApiError" && typeof statusCode === "number"
    ? new WorkflowRefError({ code: "github_failed", stage: "http", status: statusCode })
    : new WorkflowRefError({ code: "github_failed", stage: "transport" });
}

function commitFrom(answer: Answer | null, asked: { branch: string; tag: string }): string {
  const shape = () => new WorkflowRefError({ code: "github_failed", stage: "shape" });
  // A failed read, never "not found": GitHub answers a repository it cannot show this way.
  if (answer?.errors !== undefined || answer?.data?.repository === null) {
    const limited = Array.isArray(answer?.errors) && (answer.errors[0] as { type?: unknown } | null)?.type === "RATE_LIMITED";
    throw new WorkflowRefError({ code: "github_failed", stage: limited ? "rate_limit" : "graphql" });
  }
  const repository = answer?.data?.repository;
  if (!repository || repository.branch === undefined || repository.tag === undefined) throw shape();

  const readable = (n: RefNode | null) => n === null || (typeof n.prefix === "string" && typeof n.name === "string");
  if (!readable(repository.branch) || !readable(repository.tag)) throw shape();
  const branch = named(repository.branch, asked.branch);
  const tag = named(repository.tag, asked.tag);
  // Even at one commit: either can move later, and GitHub does not document which one a start uses.
  if (branch && tag) throw new WorkflowRefError({ code: "ref_ambiguous" });
  if (!branch && !tag) throw new WorkflowRefError({ code: "ref_not_found" });

  let target = (branch ?? tag)?.target;
  if (tag && target?.__typename === "Tag") target = target.target;
  // A tag may point to another tag, a tree or a blob. That does not change by asking again: the name cannot be used here.
  if (tag && typeof target?.__typename === "string" && target.__typename !== "Commit") throw new WorkflowRefError({ code: "ref_not_found" });
  if (target?.__typename !== "Commit" || typeof target.oid !== "string" || !COMMIT_SHA_RE.test(target.oid)) throw shape();
  return target.oid;
}

/** A node counts only under the exact name that was asked for. */
function named(node: RefNode | null, qualified: string): RefNode | null {
  return node && `${node.prefix}${node.name}` === qualified ? node : null;
}
