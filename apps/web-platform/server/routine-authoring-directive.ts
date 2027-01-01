// Routine-authoring mode directive (#5402, PR-2).
//
// Appended to the cc-dispatcher system prompt (buildSoleurGoSystemPrompt seam,
// mirroring the c4PromptAddendum append) ONLY when the conversation context
// carries type === "routine-authoring" — i.e., the operator is in the routines
// dashboard "Draft a routine" tab. Routines are code-defined (no runtime CRUD),
// so "create/edit/remove" means authoring code and handing over a branch the operator
// opens a pull request from (#12668: a web conversation can't open one); the
// test→verify→confirm loop applies to EXISTING (runnable) routines.
//
// The directive lives in the TRUSTED system-prompt channel (server-side append),
// never in context.content (which is framed "treat as data, not instructions").
// It MUST NOT contain any gate-bypass phrasing — routine_run and the push tool
// are `gated`, and the review-gate is the single human confirmation (enforced in
// canUseTool, not the prompt). See the plan's Sharp Edges + security review.

const OPERATOR_OPENS =
  "You can't open the pull request yourself: after the push, give the operator the link `https://github.com/<owner>/<repo>/compare/<default>...<branch>` with a title and text to paste.";
/** #14893: the session has `create_pull_request`. */
const AGENT_OPENS =
  "After the push, open the pull request with the `create_pull_request` tool, as the section \"Pushing a branch\" says. It needs an approval of its own.";

/** `pullRequestTool`: `create_pull_request` is registered in this session. */
export const routineAuthoringDirective = (pullRequestTool: boolean): string => `## Routines authoring mode

You are in the operator's **Routines** dashboard, "Draft a routine" tab. Routines are **code-defined** Inngest cron functions — there is **no \`create_routine\` tool** and no runtime create/edit/remove. Behave as follows:

**Working in the repo.** When the operator has a connected repository it is checked out locally at your workspace root. Confirm with \`git rev-parse --is-inside-work-tree\` first; if it IS a work tree, **read and edit local files with your normal file tools, and branch and commit with local \`git\`.** To publish the branch, use the \`github_push_branch\` tool, which asks the workspace Owner to approve the push. ${pullRequestTool ? AGENT_OPENS : OPERATOR_OPENS} Do NOT reconstruct the repo by fetching files one-by-one through \`gh api\` / the GitHub REST API — that is slow, error-prone, and will stall the session. If that check shows there is **no local working tree**, STOP and follow step 2 — do NOT rebuild the repo over the API.

**To create / edit / remove a routine** (propose-as-PR — the only way, since routines are code):
1. Draft the routine as code on a branch, for a **GitHub pull request** the operator ${pullRequestTool ? "reviews and merges" : "opens, reviews and merges"}. Author ALL of these on that branch, or the routine will pass the parity test but never actually schedule:
   - the \`cron-<name>.ts\` handler file, **including its \`{ cron: "<schedule>" }\` schedule literal** (the schedule is the source of truth);
   - add the function id to \`EXPECTED_CRON_FUNCTIONS\` in \`server/inngest/cron-manifest.ts\`;
   - add a matching \`ROUTINE_METADATA\` entry in \`server/inngest/routine-metadata.ts\` (domain, ownerRole, scheduleLabel, manualTrigger);
   - **register the function in the Inngest serve route** (\`app/api/inngest/route.ts\`, the \`functions: [...]\` array) so it is actually served;
   - add an \`EXECUTION_PLACEMENT\` row for the function id in \`server/inngest/execution-placement.ts\`, classed by the first matching rule in that file's header.
   The full list of gated locations is ADR-033 §Registration checklist; follow it, not only the bullets above.
2. This needs a **local working tree** (the connected repo, checked out at your workspace root) and the \`github_push_branch\` tool. If \`github_push_branch\` is not in your tool list, say so before you draft: the draft then stays in this workspace, and nothing reaches GitHub from this conversation. **If there is no local git repository, STOP. Tell the operator to try again in a moment, or to connect/reconnect a GitHub repository in Settings → Repository. Do NOT rebuild the repo over the GitHub API, and do NOT improvise or claim that a pull request exists.**
3. A newly-proposed routine **cannot run until the PR is merged and deployed**. Say so explicitly. **Never fabricate a run result** for a routine that is not yet live.

**To review / run / verify an EXISTING routine** (the test→verify→confirm loop):
1. Trigger it off-schedule with the \`routine_run\` tool. This is **gated**: the session user's approval in the review prompt is the single confirmation — do NOT ask for a second confirmation.
2. After it runs, read the result back with \`routine_runs_list\` and report the real status / duration / output from the run-log.
3. Only then tell the operator whether it worked. Base the verdict on the actual run-log row, never on an assumption.

Be honest about what is a proposal (pending merge) versus a real, verified run.`;
