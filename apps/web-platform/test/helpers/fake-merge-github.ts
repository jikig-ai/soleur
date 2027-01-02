/**
 * GitHub as the merge of #14893 sees it: one repository with one open pull request, answering in the shapes measured in
 * knowledge-base/project/specs/feat-merge-only-approval/phase-0-measurements.md. A test changes `world`; nothing is mergeable unless
 * the world says so. Every request is recorded with the permissions of the token it was sent with.
 */
import { expect } from "vitest";
import { AGENT_AUTHOR_NAME } from "@/server/agent-git-identity";

export const HEAD = "a".repeat(40);
export const BASE = "b".repeat(40);
export const OTHER = "c".repeat(40);
export const REPO_ID = 424242;
export const APP_ID = 12346;

export type Answer = { status: number; body?: unknown; raw?: string } | Error;
export interface Sent {
  method: string;
  path: string;
  body: Record<string, unknown> | undefined;
  /** The permissions its token was asked for, without `metadata`. */
  permissions: Record<string, string>;
  redirect: string | undefined;
}
type Json = Record<string, unknown>;
const toggle = (enabled: boolean) => ({ enabled });
export const run = (name: string, conclusion: string | null = "success", status = "completed") => ({ name, status, conclusion });

export function cleanWorld() {
  const long = new Date(Date.now() - 600_000).toISOString();
  return {
    repository: {
      databaseId: REPO_ID,
      nameWithOwner: "Example-Org/example-repo",
      autoMergeAllowed: false,
      squashMergeAllowed: true,
      mergeCommitAllowed: true,
      defaultBranchRef: { name: "trunk" },
      mergeQueue: null as Json | null,
    } as Json,
    pull: {
      state: "OPEN",
      isDraft: false,
      isCrossRepository: false,
      updatedAt: long,
      changedFiles: 2,
      additions: 12,
      deletions: 3,
      mergeable: "MERGEABLE",
      mergeStateStatus: "CLEAN",
      reviewDecision: null,
      headRefOid: HEAD,
      baseRefName: "trunk",
      baseRef: { target: { oid: BASE } },
      autoMergeRequest: null,
    } as Json,
    commit: { oid: HEAD, message: "planted commit title", statusCheckRollup: { state: "SUCCESS" } as Json | null },
    totalCommits: 2,
    /** Added to the GraphQL answer about the pull request. */
    errors: undefined as unknown,
    /** Merge states given before the one in `pull`, one per question. */
    statesBefore: [] as string[],
    checkRuns: [run("build"), run("test")] as Json[],
    /** When set, GitHub says that there are this many runs. */
    checkTotal: undefined as number | undefined,
    rules: [
      { type: "pull_request", ruleset_id: 1, parameters: {} },
      { type: "non_fast_forward", ruleset_id: 1 },
      { type: "deletion", ruleset_id: 1 },
    ] as Json[],
    /** What GitHub says about the App, per ruleset id; an id that is not here does not exist. */
    bypass: { 1: "never", 2: "never" } as Record<number, string | undefined>,
    /** The classic branch protection. `null`: GitHub's 404 "Branch not protected". */
    classic: null as Json | null,
    files: [{ filename: "src/billing/plans.ts" }, { filename: "package.json" }] as Json[],
    commits: [AGENT_AUTHOR_NAME, AGENT_AUTHOR_NAME] as Array<string | null>,
    workflows: { head: null as Json | null, base: null as Json | null },
    merge: { status: 200, body: { merged: true, sha: OTHER, message: "Pull Request successfully merged" } } as Answer,
    /** What the pull request says after the merge call. */
    merged: false as unknown,
    /** Called with every request before it is answered, so that a test can change the world between two of them. */
    onSent: undefined as ((s: Sent) => void) | undefined,
    /** An answer in place of the usual one, by a part of the request ("GET /rules", "PUT /merge", "graphql:MergeState", "mint:administration"). */
    instead: {} as Record<string, Answer>,
  };
}
export type World = ReturnType<typeof cleanWorld>;

/** Classic protection that has everything a merge needs. */
export const classicProtection = (over: Json = {}): Json => ({
  required_pull_request_reviews: { required_approving_review_count: 0 },
  allow_force_pushes: toggle(false),
  allow_deletions: toggle(false),
  required_linear_history: toggle(false),
  enforce_admins: toggle(false),
  ...over,
});

export function fakeGithub(world: () => World) {
  const sent: Sent[] = [];
  const mints: Json[] = [];
  const tokens = new Map<string, Record<string, string>>();
  const respond = (a: Answer): Response => {
    if (a instanceof Error) throw a;
    return new Response(a.raw ?? JSON.stringify(a.body ?? { message: "planted words of GitHub" }), { status: a.status });
  };
  const page = (all: readonly unknown[], url: URL) => {
    const size = Number(url.searchParams.get("per_page") ?? 30);
    const from = (Number(url.searchParams.get("page") ?? 1) - 1) * size;
    return all.slice(from, from + size);
  };

  function answer(req: Sent, url: URL): Answer {
    const w = world();
    w.onSent?.(req);
    const name = req.path === "/graphql" ? `graphql:${/query (\w+)/.exec(String(req.body?.query))?.[1]}` : `${req.method} ${req.path}`;
    for (const [part, a] of Object.entries(w.instead)) {
      const [verb, rest = ""] = part.split(" ");
      if (name === part || (name.startsWith(`${verb} `) && rest !== "" && name.includes(rest))) return a;
    }
    const ok = (body: unknown): Answer => ({ status: 200, body });
    if (name === "graphql:MergeState") {
      // Another number or branch would be answered about something else, in the same shape.
      expect(req.body?.variables).toEqual({ owner: "example-org", repo: "example-repo", number: 7, branch: "trunk" });
      const mergeStateStatus = w.statesBefore.shift() ?? w.pull.mergeStateStatus;
      const commits = { totalCount: w.totalCommits, nodes: [{ commit: w.commit }] };
      const repository = { ...w.repository, pullRequest: { ...w.pull, mergeStateStatus, commits } };
      return ok({ data: { repository }, ...(w.errors === undefined ? {} : { errors: w.errors }) });
    }
    if (name === "graphql:MergeWorkflows") {
      expect(req.body?.variables).toEqual({
        owner: "example-org",
        repo: "example-repo",
        head: `${HEAD}:.github/workflows`,
        base: `${BASE}:.github/workflows`,
      });
      return ok({ data: { repository: w.workflows } });
    }
    const path = req.path.replace("/repos/example-org/example-repo", "");
    if (req.method === "PUT" && path === "/pulls/7/merge") return w.merge;
    if (req.method !== "GET") throw new Error(`unexpected ${name}`);
    if (path.endsWith("/check-runs")) return ok({ total_count: w.checkTotal ?? w.checkRuns.length, check_runs: page(w.checkRuns, url) });
    if (path === "/rules/branches/trunk") return ok(w.rules);
    if (path.startsWith("/rulesets/")) {
      const id = Number(path.slice("/rulesets/".length));
      if (!(id in w.bypass)) return { status: 404 };
      return ok({ id, ...(w.bypass[id] === undefined ? {} : { current_user_can_bypass: w.bypass[id] }) });
    }
    if (path === "/branches/trunk/protection") return w.classic ? ok(w.classic) : { status: 404, body: { message: "Branch not protected" } };
    if (path === "/pulls/7/files") return ok(page(w.files, url));
    if (path === "/pulls/7/commits") return ok(page(w.commits.map((n) => ({ commit: { message: "planted commit title", author: n === null ? null : { name: n } } })), url));
    if (path === "/pulls/7") return ok({ number: 7, merged: w.merged, head: { sha: w.pull.headRefOid } });
    throw new Error(`unexpected ${name}`);
  }

  const fetch = async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const url = new URL(String(input));
    const body = typeof init?.body === "string" ? (JSON.parse(init.body) as Json) : undefined;
    if (url.pathname.endsWith("/access_tokens")) {
      mints.push(body ?? {});
      const permissions = (body?.permissions ?? {}) as Record<string, string>;
      for (const [part, a] of Object.entries(world().instead)) if (part.startsWith("mint:") && part.slice(5) in permissions) return respond(a);
      const token = `ghs_${String(tokens.size).padStart(40, "0")}`;
      tokens.set(token, permissions);
      return respond({
        status: 201,
        body: {
          token,
          expires_at: new Date(Date.now() + 3_600_000).toISOString(),
          permissions: { ...permissions, metadata: "read" },
          repositories: [{ full_name: "Example-Org/example-repo" }],
        },
      });
    }
    const token = /(ghs_\d+)/.exec(new Headers(init?.headers).get("authorization") ?? "")?.[1] ?? "";
    const req: Sent = { method: init?.method ?? "GET", path: url.pathname, body, permissions: tokens.get(token) ?? {}, redirect: init?.redirect };
    sent.push(req);
    return respond(answer(req, url));
  };
  return { fetch, sent, mints, reset: () => void ((sent.length = 0), (mints.length = 0)) };
}
