// The census of GitHub WRITES (#14893 Phase 3, Guard 3 row 11): every place in the product's code that can change something on
// GitHub is a row below, under the reason why it needs no merge card. A new write, a moved one or one that is gone turns this
// test red until its row says so. It covers what test/census-git-push-sites.test.ts (the git pushes) does not: REST and GraphQL.
//
// The sentence this keeps true, once the setting of #14893 is on for a workspace: in a web conversation, the agent changes the
// default branch only through a merge the Owner approved. Two paths are stated exceptions (#14926 before any customer):
//   - `edit_c4_diagram` writes to the default branch today. Phase 6 stops registering it while the setting is on.
//   - the knowledge-base sync of older conversations pushes `knowledge-base/` (a git push, so it is in the other census).
//
// What the scan reads, and what it cannot see, is in test/helpers/github-write-scan.ts. Two limits of this list itself:
//   - a row that says `<dynamic>` names the verb and not the path, so a changed path stays the same row;
//   - a program that the server starts is a row at most (`program gh`), not what it then does. The jobs on our own repository start
//     scripts (`scripts/rule-prune.sh`, `scripts/content-publisher.sh`) and runs of Claude with a token, and `event-ship-merge.ts`
//     starts one that merges. No customer's repository is in their reach.
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";
import { githubWrites, identifiersIn, type GithubWrite } from "./helpers/github-write-scan";

const APP = join(__dirname, "..");
/** The product's code. `scripts/` holds tools our own people run; `test/` is not shipped. */
const ROOTS = ["server", "app", "lib", "components", "hooks"];
const SKIP_DIRS = new Set(["node_modules", ".next", "test", "tests", "e2e", "__tests__"]);

type Table = Record<string, string[]>;
const DISPATCH = ["POST actions/workflows/{workflow_id}/dispatches"];
const ISSUE = "PATCH issues/{issue_number}";
const COMMENT = "POST issues/{issue_number}/comments";
const LABEL = "POST issues/{issue_number}/labels";
const UNLABEL = "DELETE issues/{issue_number}/labels/{name}";

/** The one merge an agent can reach. It runs only with the Owner's approval of that pull request, head and base. */
const MERGE_CARD: Table = { "server/github-merge.ts": ["PUT pulls/{}/merge"] };

/** An agent's tool with an approval card of its own. Neither changes a branch itself; the workflow that one starts has its own token. */
const OWN_CARD: Table = {
  "server/web-pull-request-tool.ts": ["POST <dynamic>"], // opens a pull request
  "server/trigger-workflow.ts": ["POST actions/workflows/{}/dispatches"],
};

/** The stated exception: the diagram's editor in the app (a person's save) and the agent's `edit_c4_diagram` share it. */
const DIAGRAMS: Table = { "server/c4-writer.ts": ["PUT contents/{}", "PUT contents/{}"] };

/** A person's click on the board, and five tools of the older agent behind its own question (`workstream-tools.ts`). Issues, no branch. */
const BOARD: Table = {
  "server/workstream/mutate-workstream-issue.ts": [
    "rest issues.create",
    "rest issues.setLabels",
    "rest issues.setLabels",
    "rest issues.update",
    "rest issues.update",
    "rest issues.update",
    "rest issues.update",
    "rest issues.update",
  ],
};

/** A signed-in person's own click: a save, an upload, a delete, an undo. */
const PERSON: Table = {
  "app/api/kb/file/[...path]/route.ts": ["DELETE contents/{}", "PATCH git/refs/heads/{}", "POST git/commits", "POST git/trees"],
  "app/api/kb/upload/route.ts": ["PUT contents/{}"],
  "app/api/dashboard/today/[id]/undo/route.ts": [
    "DELETE git/refs/{ref}",
    "DELETE git/refs/{ref}",
    "DELETE issues/comments/{comment_id}",
    UNLABEL,
    "DELETE pulls/comments/{comment_id}",
    "PATCH pulls/{pull_number}",
    "request <dynamic>", // one of the two comment deletes above, chosen by a variable
  ],
};

/** The background agent: each class of action has its own grant. It creates branches and commits; it moves no branch. */
const BACKGROUND_AGENT: Table = {
  "server/inngest/functions/agent-on-spawn-requested.ts": [
    "POST git/blobs",
    "POST git/commits",
    "POST git/refs",
    COMMENT,
    LABEL,
    "POST pulls/{pull_number}/comments",
  ],
};

/** Our own repositories: no customer's branch is in reach. The owner each call names is checked below. */
const OWN_REPOSITORY: Table = {
  "server/inngest/functions/_cron-community-publication.ts": [ISSUE, ISSUE, "POST issues"],
  "server/inngest/functions/_cron-safe-commit.ts": [
    "POST check-runs",
    COMMENT,
    LABEL,
    "POST pulls",
    "PUT pulls/{pull_number}/merge",
    "PUT pulls/{pull_number}/merge",
    "graphql <dynamic>", // sends the mutation below
    "graphql mutation",
  ],
  "server/inngest/functions/_cron-shared.ts": ["POST issues", "POST issues"],
  "server/inngest/functions/cron-actions-queue-health-dispatch.ts": DISPATCH,
  "server/inngest/functions/cron-bot-pr-reaper.ts": [ISSUE, ISSUE, COMMENT, "PUT pulls/{pull_number}/update-branch"],
  "server/inngest/functions/cron-bug-fixer.ts": [UNLABEL, UNLABEL, UNLABEL, LABEL, LABEL, LABEL, "POST labels"],
  "server/inngest/functions/cron-cloud-task-heartbeat.ts": [ISSUE, "POST issues", COMMENT, COMMENT, COMMENT],
  "server/inngest/functions/cron-content-publisher.ts": [ISSUE, COMMENT],
  "server/inngest/functions/cron-content-vendor-drift.ts": ["POST issues", "POST labels"],
  "server/inngest/functions/cron-dev-migration-drift.ts": DISPATCH,
  "server/inngest/functions/cron-domain-model-drift.ts": DISPATCH,
  "server/inngest/functions/cron-expenses-verify-by.ts": DISPATCH,
  "server/inngest/functions/cron-follow-through-monitor.ts": ["program gh", "program gh"], // labels
  "server/inngest/functions/cron-gh-pages-cert-reissue.ts": ["PUT pages"],
  "server/inngest/functions/cron-github-app-drift-guard.ts": [ISSUE, "POST issues", "POST issues", COMMENT, COMMENT],
  "server/inngest/functions/cron-inngest-config-drift.ts": DISPATCH,
  "server/inngest/functions/cron-kb-template-health.ts": [ISSUE, "POST issues", COMMENT, COMMENT],
  "server/inngest/functions/cron-linkedin-token-check.ts": [ISSUE, "POST issues", COMMENT, COMMENT],
  "server/inngest/functions/cron-machinery-drain.ts": DISPATCH,
  "server/inngest/functions/cron-main-health-monitor.ts": DISPATCH,
  "server/inngest/functions/cron-membership-health.ts": ["POST issues", COMMENT],
  "server/inngest/functions/cron-merge-queue-stall-dispatch.ts": DISPATCH,
  "server/inngest/functions/cron-nag-4216-readiness.ts": [COMMENT],
  "server/inngest/functions/cron-oauth-probe.ts": [ISSUE, "POST issues", COMMENT, COMMENT],
  "server/inngest/functions/cron-review-reminder.ts": DISPATCH,
  "server/inngest/functions/cron-ruleset-bypass-audit.ts": [ISSUE, "POST issues", COMMENT],
  "server/inngest/functions/cron-sentry-alert-drift.ts": DISPATCH,
  "server/inngest/functions/cron-skill-freshness.ts": ["POST issues", "POST labels"],
  "server/inngest/functions/cron-stale-deferred-scope-outs.ts": [ISSUE, ISSUE, COMMENT, COMMENT],
  "server/inngest/functions/cron-strategy-review.ts": ["POST issues", "POST labels"],
  "server/inngest/functions/cron-supabase-advisor-scan.ts": DISPATCH,
  "server/inngest/functions/cron-supabase-disk-io.ts": [ISSUE, "POST issues", COMMENT, COMMENT],
  "server/inngest/functions/cron-supabase-watchdog-dispatch.ts": DISPATCH,
  "server/inngest/functions/cron-terraform-drift.ts": DISPATCH,
  "server/inngest/functions/event-cf-token-expiry-check.ts": [ISSUE, "POST issues", COMMENT, COMMENT],
  "server/inngest/functions/event-scheduled-reminder.ts": [ISSUE, COMMENT, COMMENT],
  "server/inngest/functions/event-ship-merge.ts": [COMMENT, LABEL, "program gh"],
  "server/inngest/functions/oneshot-4650-monitor-close.ts": [ISSUE, COMMENT],
  "server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts": [COMMENT],
  "server/inngest/functions/oneshot-heartbeat-recovery-verify.ts": [COMMENT],
  "server/inngest/functions/sla-issue-process.ts": [ISSUE, COMMENT, COMMENT, LABEL, LABEL],
  "server/watchdog-dispatch-clock.ts": DISPATCH,
};

/** The GitHub client itself: tokens, sign-in, and the functions the rows above call. None merges or moves a branch. */
const CLIENT: Table = {
  "server/github-api.ts": ["<dynamic> <dynamic>", "DELETE <dynamic>"],
  "server/github-app.ts": [
    "DELETE {}/installation/token",
    "POST <dynamic>", // `createRepo`: a new repository, on the person's click while connecting
    "POST issues", // `createIssue`: the older agent's tool, behind its own question to the person
    "POST pulls", // `createPullRequest`: the same, and the knowledge-base sync's pull request
    "POST {}/app/installations/{}/access_tokens",
    "POST {}/app/installations/{}/access_tokens",
  ],
  "app/api/auth/github-resolve/callback/route.ts": ["DELETE https://api.github.com/applications/{}/token", "POST https://github.com/login/oauth/access_token"],
};

/** GraphQL questions: they change nothing. A `mutation` string is a row of its own, under `graphql mutation`. */
const READS: Table = {
  "server/github-merge-state.ts": ["POST /graphql", "graphql <dynamic>", "graphql <dynamic>"],
  "server/github-read-tools.ts": ["POST /graphql"],
  "server/workflow-ref.ts": ["POST /graphql"],
};

/** The broker's closed list of what it lets through with an approval. A merge is not on it (Guard 3 row 6). */
const BROKER_LIST: Table = {
  "server/approval/canonical.ts": ["POST <dynamic>", "POST <dynamic>"],
  "server/egress-adapters/cloudflare/handler.ts": ["<dynamic> <dynamic>"], // sends on what the broker's rules let through
};

/** The mail service. In two parts, because test/resend-sender-domain.test.ts takes every file with the whole address for a sender. */
const MAIL = `POST https://${"api.resend.com"}/emails`;

/** A write, but not to GitHub. */
const NOT_GITHUB: Table = {
  "app/api/analytics/track/route.ts": ["POST <dynamic>"],
  "app/api/keys/route.ts": ["POST /api/keys rejected unknown provider"], // a log line
  "app/api/waitlist/waitlist.ts": ["POST <dynamic>"],
  "components/support/use-support-chat.ts": ["stray rest"], // the rest of a text
  "lib/legal-acceptance-client.ts": ["POST <dynamic>"],
  "lib/workstream-feed.ts": ["stray rest"], // the same
  "server/cf-cache-purge.ts": ["POST <dynamic>"],
  "server/codex-app-server-handshake.ts": ["request <dynamic>"], // JSON-RPC to a local process
  "server/codex-app-server-session.ts": Array<string>(8).fill("request <dynamic>"),
  "server/domain-router.ts": ["POST https://api.anthropic.com/v1/messages"],
  "server/dsar-export.ts": ["POST <dynamic>"],
  "server/egress-chain/line-scrub.ts": ["<dynamic> <assigned>"], // a field of a log line
  "server/factory-orchestrator-privacy.ts": ["POST {}{}"],
  "server/inngest/functions/_cron-shared.ts": ["POST <dynamic>", "POST <dynamic>", "POST https://api.anthropic.com/v1/messages"],
  "server/inngest/functions/cron-bug-fixer.ts": [MAIL],
  "server/inngest/functions/cron-gh-pages-cert-reissue.ts": ["PATCH /zones/{}/dns_records/{}"], // Cloudflare
  "server/inngest/functions/cron-github-app-drift-guard.ts": [MAIL],
  "server/inngest/functions/cron-oauth-probe.ts": [MAIL],
  "server/inngest/functions/cron-ux-audit.ts": Array<string>(2).fill("POST {}/storage/v1/object/ux-audit-artifacts/{}"),
  "server/inngest/functions/oneshot-gdpr-gate-50d-eval.ts": ["POST <dynamic>"],
  "server/model-relay.ts": ["POST <dynamic>"],
  "server/opencode-broker-sidecar.ts": ["POST <dynamic>"],
  "server/service-tools.ts": ["POST <dynamic>", "PUT <dynamic>"],
  "server/token-validators.ts": ["<dynamic> <dynamic>"],
};

const TABLES = [MERGE_CARD, OWN_CARD, DIAGRAMS, BOARD, PERSON, BACKGROUND_AGENT, OWN_REPOSITORY, CLIENT, READS, BROKER_LIST, NOT_GITHUB];
const DECLARED = TABLES.flatMap((t) => Object.entries(t).flatMap(([file, writes]) => writes.map((w) => `${file} ${w}`))).sort();

/** How a call names one of our own repositories' owner. */
const OUR_OWNERS = new Set(["REPO_OWNER", "PROBE_ISSUE_OWNER", "KB_TEMPLATE_OWNER", "TRACKING_ISSUE_OWNER"]);
/** Files whose calls do not name it themselves, with what the scan reads there and why it is ours. */
const OWNER_ELSEWHERE: Record<string, string> = {
  "server/inngest/functions/_cron-community-publication.ts": "args", // both callers in cron-community-monitor.ts pass REPO_OWNER
  "server/inngest/functions/cron-stale-deferred-scope-outs.ts": "PROBE_ISSUE_OWNER | args", // `args` builds the search text
  "server/watchdog-dispatch-clock.ts": "null", // `...wf`, whose owner is REPO_OWNER
};

/** The functions that write for their caller: a row above is where the write is, this is who can reach it. */
const WRAPPERS: Table = {
  writeC4Diagram: ["app/api/kb/c4/[...path]/route.ts", "server/c4-concierge-tools.ts"], // writes to the default branch
  createPullRequest: ["server/github-tools.ts", "server/kb-sync-side-pr.ts"],
  createIssue: ["components/workstream/workstream-board.tsx", "server/github-tools.ts"], // the board has a function of its own by that name
  createRepo: ["app/api/repo/create/route.ts"],
  triggerWorkflow: ["server/github-tools.ts"],
  enableAutoMergeSquash: ["server/inngest/functions/cron-bug-fixer.ts"], // our own repo cron only; any other caller fails the census
};
const WRAPPER_HOME: Record<string, string> = {
  writeC4Diagram: "server/c4-writer.ts",
  createPullRequest: "server/github-app.ts",
  createIssue: "server/github-app.ts",
  createRepo: "server/github-app.ts",
  triggerWorkflow: "server/trigger-workflow.ts",
  enableAutoMergeSquash: "server/inngest/functions/_cron-safe-commit.ts",
};

const walk = (dir: string): string[] =>
  readdirSync(dir).flatMap((f) => {
    const p = join(dir, f);
    if (statSync(p).isDirectory()) return SKIP_DIRS.has(f) ? [] : walk(p);
    return /\.(tsx?|mts|mjs)$/.test(f) && !f.endsWith(".d.ts") && !/\.(test|spec)\.[cm]?[jt]sx?$/.test(f) ? [p] : [];
  });

const FOUND = new Map<string, GithubWrite[]>();
const CALLERS: Table = Object.fromEntries(Object.keys(WRAPPERS).map((name) => [name, []]));
for (const root of ROOTS) {
  if (!existsSync(join(APP, root))) throw new Error(`no such folder: ${root}`);
  for (const abs of walk(join(APP, root))) {
    const src = readFileSync(abs, "utf8");
    const file = relative(APP, abs);
    const writes = githubWrites(src, abs);
    if (writes.length > 0) FOUND.set(file, writes);
    for (const name of identifiersIn(src, abs, Object.keys(WRAPPERS))) if (WRAPPER_HOME[name] !== file) CALLERS[name].push(file);
  }
}
const rows = (found: ReadonlyMap<string, GithubWrite[]>): string[] => [...found].flatMap(([file, writes]) => writes.map((w) => `${file} ${w.what}`)).sort();

describe("census: every write to GitHub has a stated reason (#14893)", () => {
  it("the writes in the code equal the tables", () => {
    expect(rows(FOUND)).toEqual(DECLARED);
  });

  it("who can call a function that writes for its caller is listed too", () => {
    expect(Object.fromEntries(Object.entries(CALLERS).map(([name, files]) => [name, [...files].sort()]))).toEqual(WRAPPERS);
    // A new caller is seen, also through the module's name, destructuring or string-named import, and not in a comment.
    const names = Object.keys(WRAPPERS);
    expect(identifiersIn('import { writeC4Diagram as w } from "./c4-writer"; w({});', "a.ts", names)).toEqual(["writeC4Diagram"]);
    expect(identifiersIn('import * as c4 from "./c4-writer"; c4["writeC4Diagram"]({});', "a.ts", names)).toEqual(["writeC4Diagram"]);
    expect(identifiersIn('import * as c4 from "./c4-writer"; const { "writeC4Diagram": w } = c4; w({});', "a.ts", names)).toEqual(["writeC4Diagram"]);
    expect(identifiersIn('import * as c4 from "./c4-writer"; const { ["writeC4Diagram"]: w } = c4; w({});', "a.ts", names)).toEqual(["writeC4Diagram"]);
    expect(identifiersIn('import { "writeC4Diagram" as w } from "./c4-writer"; w({});', "a.ts", names)).toEqual(["writeC4Diagram"]);
    expect(identifiersIn("// writeC4Diagram\nexport const a = 1;", "a.ts", names)).toEqual([]);
  });

  it("two files can merge a pull request by a REST call: the approved merge, and the jobs on our own repository", () => {
    expect([...new Set(DECLARED.filter((r) => r.endsWith("/merge")).map((r) => r.split(" ")[0]))]).toEqual([
      "server/github-merge.ts",
      "server/inngest/functions/_cron-safe-commit.ts",
    ]);
  });

  it("a job listed under our own repository names our owner in each call", () => {
    const other: string[] = [];
    for (const file of Object.keys(OWN_REPOSITORY)) {
      for (const w of FOUND.get(file) ?? []) if (w.owner !== undefined && !OUR_OWNERS.has(w.owner ?? "") && OWNER_ELSEWHERE[file] !== String(w.owner)) other.push(`${file} ${w.what} owner=${w.owner}`);
    }
    expect(other).toEqual([]);
  });
});

describe("the scan sees a new write in each spelling (Guard 3 row 11)", () => {
  const target = "server/cc-github-push.ts";
  const src = readFileSync(join(APP, target), "utf8");
  const withPlanted = (planted: string) => rows(new Map([...FOUND, [target, githubWrites(`${src}\n${planted}`, target)]]));

  it("must pass: the same file unchanged", () => {
    expect(withPlanted("")).toEqual(DECLARED);
  });

  it.each([
    ["a route string", 'export const p = (o: any) => o.request("PUT /repos/{owner}/{repo}/pulls/{n}/merge", {});', "PUT pulls/{n}/merge"],
    ["a route in a variable", 'const r = "POST /repos/{owner}/{repo}/merges"; export const p = (o: any) => o.request(r);', "POST merges"],
    ["the client's function", "export const p = (a: string) => githubApiPost(1, `/repos/${a}/${a}/contents/x`, {}, \"PUT\");", "PUT contents/x"],
    ["the same under another name", 'import { githubApiPost as send } from "./github-api"; export const p = () => send(1, "/repos/{a}/{b}/merges", {});', "POST merges"],
    ["the same through the module", 'import * as api from "./github-api"; export const p = () => api.githubApiDelete(1, "/repos/{a}/{b}/git/refs/x", {});', "DELETE git/refs/x"],
    ["the same by string key (post)", 'import * as api from "./github-api"; export const p = () => api["githubApiPost"](1, "/repos/a/b/pulls/1/merge", {}, "PUT");', "PUT /repos/a/b/pulls/1/merge"],
    ["the same by string key (delete)", 'import * as api from "./github-api"; export const p = () => api["githubApiDelete"](1, "/repos/a/b/git/refs/heads/main");', "DELETE /repos/a/b/git/refs/heads/main"],
    ["the function handed on", "export const p = githubApiPost;", "stray githubApiPost"],
    ["the typed client", "export const p = (o: any) => o.rest.pulls.merge({});", "rest pulls.merge"],
    ["a plain fetch", 'export const p = (u: string) => fetch(u, { method: "PATCH" });', "PATCH <dynamic>"],
    ["a fetch whose method is a variable", "export const p = (u: string, method: string) => fetch(u, { method });", "<dynamic> <dynamic>"],
    ["the typed client, taken apart", "export const p = ({ rest }: any) => rest.pulls.merge({});", "stray rest"],
    ["the same under another name", "export const p = (o: any) => { const { rest: r } = o; return r.pulls.merge({}); };", "stray rest"],
    ["a group of the typed client", "export const p = (o: any) => { const g = o.rest.pulls; return g.merge({}); };", "stray rest"],
    ["the typed client by strings", 'export const p = (o: any) => o["rest"]["pulls"]["merge"]({});', "rest pulls.merge"],
    ["a request by a string", 'export const p = (o: any, r: string) => o["request"](r);', "request <dynamic>"],
    ["a wrapper with a path of ours", 'export const p = () => ghFetch("/repos/a/b/pulls/1/merge", { method: "PUT" });', "PUT /repos/a/b/pulls/1/merge"],
    ["a quoted method", 'export const p = (u: string) => fetch(u, { "method": "PUT" });', "PUT <dynamic>"],
    ["a method set later", 'export const p = (u: string, i: any) => { i.method = "PUT"; return fetch(u, i); };', "PUT <assigned>"],
    ["a mutation after a comment", "export const p = `# note\n mutation M { mergePullRequest(input: {}) { clientMutationId } }`;", "graphql mutation"],
    ["a mutation after a fragment", "export const p = `fragment F on PullRequest { id } mutation { mergePullRequest(input: {}) { clientMutationId } }`;", "graphql mutation"],
    ["a GraphQL text in a variable", "export const p = (o: any, q: string) => o.graphql(q);", "graphql <dynamic>"],
    ["destructured graphql", "export const p = ({ graphql }: any, q: string) => graphql(q);", "graphql <dynamic>"],
    ["aliased destructured graphql", "export const p = (o: any, q: string) => { const { graphql: g } = o; return g(q); };", "stray graphql"],
    ["the gh program", 'export const p = () => execFile("gh", ["pr", "close", "1"]);', "program gh"],
    ["the gh program by full path", 'export const p = () => execFile("/usr/bin/gh", ["pr", "merge", "1"]);', "program gh"],
    ["the gh program in a shell", 'export const p = () => exec("cd x && gh pr close 1");', "program gh"],
    ["the gh program by full path in a shell", 'export const p = () => exec("/usr/bin/gh pr merge 1");', "program gh"],
    ["the gh program with flags in a shell", 'export const p = () => exec("gh -R a/b pr merge 1");', "program gh"],
    ["the gh program through bash -c", 'export const p = () => execFile("bash", ["-c", "gh pr merge 1"]);', "program gh"],
    ["the gh program through env", 'export const p = () => spawn("env", ["GH_TOKEN=x", "gh", "pr", "merge", "1"]);', "program gh"],
    ["a fetch of a request object", "export const p = (u: string, method: string) => fetch(new Request(u, { method }));", "<dynamic> <dynamic>"],
    ["a GraphQL mutation", "export const p = `mutation M { mergePullRequest(input: {}) { clientMutationId } }`;", "graphql mutation"],
  ])("%s", (_name, planted, what) => {
    const red = withPlanted(planted);
    expect(red).not.toEqual(DECLARED);
    expect(red).toContain(`${target} ${what}`);
  });

  it("Next.js server routes under app/api/ are not treated as browser code (FQ-1 / SE-F1)", () => {
    const writes = githubWrites('export const p = () => ghFetch("/repos/a/b/pulls/1/merge", { method: "PUT" });', "app/api/x/route.ts");
    expect(writes.map((w) => w.what)).toContain("PUT /repos/a/b/pulls/1/merge");
  });
});
