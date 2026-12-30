---
title: "fix(security): give the web conversation's command line a read-only GitHub token"
date: 2026-12-30
slug: fix-cc-sandbox-read-only-github-token
branch: feat-one-shot-12668-cc-sandbox-read-only-token
issue: 12668
closes: 12668
type: fix
priority: p1-high
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(security): give the web conversation's command line a read-only GitHub token

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-30. Plan review: architecture, TypeScript, simplicity, user flow and sharp-edges reviewers. Deepening: security, observability, test design and
user impact reviewers. Rulings: CTO, CLO, CPO agents.

What changed because of the reviews:

1. The approved push sends the commit of the branch the agent names. Until now it sent the workspace root's commit, which is not where skills work.
2. Offering the push tool to more sessions waits for the owner's written decision; everything else ships without it.
3. A session whose narrow token is refused also loses package downloads, and the plan says so.
4. The agent must not send users to Disconnect, which deletes the workspace, or to a new conversation while a push waits for approval.
5. Phase 0 tests GitHub's GraphQL writes too, because `gh pr merge` uses them, and counts the production installations.
6. The test lists come from a prototype of Phases 1 and 2 and the branch binding, which turned up red and empty tests that reading had missed.

## Overview

In a web conversation (the "cc" runner) the agent's shell holds a GitHub token that can change the connected repository, and every other
repository the GitHub App installation covers. The workspace Owner's approval covers Soleur's own tools but not the shell, so a member's agent
can push, open or merge a pull request, or start a workflow without the Owner.

This plan makes GitHub itself refuse those writes: the shell's token is created with read permissions only, for the connected repository only.
It also closes two nearby ways a write-capable token reaches the shell: the user's own stored GitHub token, and the server's token that a
planted git URL setting could divert. The Owner-approved push then sends the right commit.

It does not claim the shell can never obtain write access. Two routes stay open, each with its own issue. The server runs git inside the agent-writable workspace, so a planted git filter could run as the server's user. And on a public repository GitHub accepts a new issue from any installation token, whatever its permissions.

**One decision belongs to the owner** (legal risk, row P3 in `decision-challenges.md`): may the push tool be offered to sessions without Agent web access
before the approval card shows the commits and files being published? ADR-309 item 11 requires either that card or the owner's written acceptance.
The CLO recommends accepting, until the card ships and no later than 2027-02-28. Without an answer the fix ships anyway, and those sessions cannot push.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs, app_dirs=apps/web-platform, next_bundled_docs=present; only three sentences in existing components change)

## Research Insights

**Premise validation.** #12668 is open and no PR closes it (#14988 is this branch's draft). #14893 (the Owner approves the merge
instead of each push or pull request) is open and blocked by it. The approval queue was read as on for every production workspace on 2026-12-28, so the re-evaluation trigger
fired. All code anchors in the issue were re-verified on this branch.

**Where a GitHub token reaches the shell today**

| Route | Finding | This plan |
|---|---|---|
| Environment, minted token | `realSdkQueryFactory` in `server/cc-dispatcher.ts` mints an unscoped token; it becomes `GH_TOKEN` and `GIT_INSTALLATION_TOKEN` | Read-only, connected repository only |
| Environment, stored token | The session user's own Connected Services GitHub token rides as `GITHUB_TOKEN` | No longer handed to any conversation |
| Askpass helper on disk | Fixed text that reads the environment variable; holds no token | Unchanged |
| `.git/config`, remote URLs, process arguments | No token is written there | Unchanged |
| `gh` config | `gh` prefers `GH_TOKEN`; no login is stored | Unchanged |
| `/proc` | Masked in the sandbox | Unchanged |
| Token refresh | None: a conversation keeps the token it started with, for at most one hour | Unchanged |
| Warm conversations with an older token | Conversations end with the container restart at deploy. A copy saved to a file works for at most one hour | Accepted, recorded |
| Server-side git in the workspace | `gitWithInstallationAuth` mints an unscoped token for pull and fetch; a planted `url.<x>.insteadOf` or merge driver receives it | Read-only for everything but push. The token still covers every repository of the installation |
| Same-user code execution through a git filter | Open (`server/host-git.ts` documents it) | New issue |
| Legacy runner's Owner-approved push | Write token through workspace git config | Same new issue |

When a workspace's web access is running, the sandbox already carries no GitHub credential. So the write token reaches the shell exactly in
the sessions without running web access, and today the push tool registers only with web access switched on. The two sets hardly overlap, so most
sessions that lose command-line pushes have no push tool until the owner decides (Phase 3, part B).

**Cache.** `generateInstallationToken` keys its cache by app kind, installation, sorted permissions and repositories. A read-only and a
write token for the same installation cannot be served for each other (`test/github-app-token-scope.test.ts`). It does not check which
permissions GitHub returned. The cc mint's 60-minute floor equals the token's lifetime, so that call always mints afresh.

**Server code that needs write, and keeps it.** `server/github-api.ts`, the sealed approved push (`mintForSealedPush`), the knowledge-base sync
push (`server/kb-sync-publish.ts`), the legacy push (`server/push-branch.ts`), and the crons. All ten `gitWithInstallationAuth` call sites
(`GIT_AUTH_SITES` in `test/census-git-push-sites.test.ts`) pass the git verb first; only `push` needs write.

**Accepted permissions.** Five sampled unscoped mints, all from one customer installation, listed all six permission keys. Levels are not logged, and
other installations are unmeasured. Phase 0 counts them.

**Which commit the approved push sends.** Today it is the commit at `<workspace>/.git/HEAD` (`server/approval/workspace-head.ts`). Skills commit in
`<workspace>/.worktrees/<name>`, so after this change the approved push would send the root's commit instead of the work and report success. Phase 3 fixes that.

**Learnings applied** (under `knowledge-base/project/learnings/`)

- `2026-10-06-a-permission-table-is-not-the-endpoint-and-the-first-real-run-found-it.md`: a read-only token got a 403 the documentation did not
  predict. Phase 0 measures the real endpoints.
- `2026-05-20-github-app-installation-grant-vs-manifest-three-plane-drift.md`: the accepted grant can lag the manifest. A refused mint gives no token.
- `test-failures/2026-06-15-source-grep-test-breaks-on-symbol-extraction-only-full-suite-catches.md`: grep the tests for source-text pins before
  renaming anything in `cc-dispatcher.ts`.
- `2026-05-13-mirror-with-debounce-vs-report-silent-fallback-for-high-cardinality-surfaces.md`: debounce per-event mirrors.
- `2026-05-12-centralized-at-helper-boundary-transforms-overclaim-in-acs-and-disclosures.md`: scope every "never" sentence to what enforces it.

**Property list**

- P1. The GitHub credential the shell receives has read permissions only. GitHub refuses its pushes, pull requests, merges and workflow starts. Known exception: new issues on public repositories.
- P2. It is limited to the connected repository, so it reaches no other private one; if GitHub answers with another one, the shell gets no token.
- P3. A read-only mint never yields, or caches, a token with a wider level.
- P4. A URL or proxy setting planted in the workspace cannot divert a write token from a server pull or fetch. Filters and merge drivers are not covered (new issue).
- P5. The Owner-approved push sends the commit the agent means. With the owner's decision it is offered in every connected session with the approval queue on. Where it is not offered, the agent says why and what the user can do.
- P6. What the agent and the product say matches what works.
- P7. We can see when users hit the new limit, and when the mint fails.

**Cut list**

- More must-ask command patterns: settled as insufficient; P1 covers them.
- `mintScopedInstallationToken`: refuses private repositories that allow forking, so ordinary repositories would lose `gh`; P3 is met in the shared helper.
- A runtime flag: a switch that restores the write token is the hole itself. Rollback is a revert.
- A fallback to a smaller permission set: untested code for a case not seen yet. Phase 0 counts installations; any gap returns to the CTO.
- A branded token type: a call-site test covers the same drift with less churn.
- Prefilled GitHub links: paste text covers the need.
- Checking out the branch at the workspace root before a push: it would hold the knowledge-base sync for the whole approval wait.
- A note on the GitHub card: a new interface element; the page intro carries the fact.

**Conventions.** Sentry mirrors pass `null` first with the error class in `extra`, never the Error (#8629). Tests use synthetic
tokens. Cite anchors, not line numbers. No registry skill or agent overlaps with this work.

### Research reconciliation

| Claim in the brief | Reality | Plan response |
|---|---|---|
| Command-line pushes stop in sessions without Soleur's push tool | Those are nearly all the sessions that hold the token | Offer the push tool in every connected session, once the owner accepts (Phase 3, part B) |
| Merge is one of the approved tools to route to | The web runner registers no pull-request, merge, issue or workflow tool | Hand-off text until #14893 |
| Git LFS may break | LFS hosts were never reachable from the sandbox | No change |
| The agent offers to file an issue with `create_issue` | That tool is not registered on the web runner | Offer paste-ready text |

## What stops working, and what to do instead

This applies to the shell in web conversations, including when a Soleur skill runs the command.

| Stops | Instead |
|---|---|
| `git push`, push tool listed | The agent asks for `github_push_branch`; the Owner approves |
| `git push`, no push tool because Agent web access is off | The Owner can switch on Agent web access in Settings and approve the push from a new conversation. With it on, `gh` in the shell stops working and private repositories cannot be read |
| Opening, editing, readying or merging a pull request | The agent pushes with approval, then gives the GitHub compare link with a title and text to paste. The user opens and merges on GitHub |
| Editing, closing, labelling or commenting on issues, and opening them in a private repository | Text to paste and the link where it goes |
| Opening issues in a public repository: GitHub still accepts it, but the agent is told not to | Text to paste and the link where it goes |
| Starting or re-running a workflow, writing checks | The user does it on GitHub; the agent reads the result |
| Releases, tags and other repository writes | The user does it on GitHub |
| Reading other private repositories of the same installation | Not available from the conversation |
| All shell network access, including package downloads, when the narrow token is refused (repository renamed or deselected, or an installation that does not own it) | The agent says what is unavailable and that the Owner can check the repository's name and the Soleur app's access |
| Using the user's own stored GitHub token | Not available in any conversation |

Reading issues, pull requests, diffs and logs, and `git fetch`, `pull` and `clone` of the connected repository, keep working. LFS and release
uploads never worked there. 160 skill files use `gh` or `git push`. A push or draft pull request refused at the start of a skill (`one-shot` makes both) is
not a stop: the local work continues. Skills that end in a write (`ship`, `merge-pr`, `triage`, `fix-issue` and others) stop at that last step and say so.
The agent asks for one push when the work is finished, not one per commit.

If the push tool is missing, the agent says so before starting work that needs a push. #14893 plans pull requests and an Owner-approved merge from the conversation.

## User-Brand Impact

- **If this lands broken, the user experiences:** a web conversation whose `gh` and `git fetch` fail on their own repository, or one that cannot publish the work it just did.
- **If the push waits or is refused, the user can lose:** commits on a worktree branch and uncommitted files, if the workspace is disconnected or cloned again before the push.
- **If this leaks, the user's repository is exposed via:** a member's agent, or text injected into one, using the shell's token to push, merge or start a workflow the Owner never approved, in any repository the installation covers.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one unapproved merge or workflow run in one customer's repository breaks the product's promise of no unapproved consequential action, so it is not an aggregate-pattern risk.

CPO signed off with conditions C1 to C3 (Phases 4 and 5). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

Tests come first in each phase (`cq-write-failing-tests-before`). Phases 1 to 4 ship in one deploy, except Phase 3 part B.

### Phase 0. Measure before coding

Write `apps/web-platform/scripts/spike/probe-readonly-installation-token.ts`, modelled on `scripts/spike/reproduce-gh-403.ts`. It mints with the
six keys at read for one repository, never prints a token, revokes it at the end, and prints one status per row:

1. Installations: from `GET /app/installations` of the customer App, print only how many lack each of the six keys. Any count above zero goes back to the CTO before Phase 1.
2. Mint: status, returned permission levels and repository `full_name`. Also a mint for a repository name the installation does not hold, and one under the old name of a renamed test repository.
3. Reads: repository, issues, pull-request list and diff, workflow runs and a job log, check runs, a contents file, `git ls-remote`.
4. Writes with payloads that are invalid on purpose, so nothing is created: issue, pull request, merge, workflow dispatch, git ref, check re-run. Run
   each with a write-scoped token too, on a disposable test repository, as the control. A row counts only when the read-only token gets 403 and the
   control gets something else. Add the GraphQL mutations `gh` uses: `mergePullRequest`, `enablePullRequestAutoMerge`, `createPullRequest`, `createIssue`. These
   count when the reply carries a `FORBIDDEN` error and the control's does not.
5. A second private repository of the installation: expected 404.
6. The exact refusal text of `gh` and of `git push --dry-run`, for the Phase 5 matcher.

Run it from `apps/web-platform`. The customer App's id is in `soleur/prd` and its key only in `soleur-github-app/prd` (ADR-350), so rows 1 and 2 run against production, where they create nothing but a
token that is revoked at the end:

```bash
doppler run -p soleur -c prd --only-secrets CUSTOMER_GITHUB_APP_ID -- \
  doppler run -p soleur-github-app -c prd --only-secrets CUSTOMER_GITHUB_APP_PRIVATE_KEY -- \
  ./node_modules/.bin/tsx scripts/spike/probe-readonly-installation-token.ts
```

Rows 3 to 6 use disposable repositories of our own organisation, never a customer's. If the customer App is not installed there, use the App from `soleur/dev` for them and say so in the output. Save the output to
`knowledge-base/project/specs/archive/20261230-193516-feat-one-shot-12668-cc-sandbox-read-only-token/phase0-probe.md`, which `ship` copies into the PR body.
Stop and return to the CTO if a read fails or a write is not refused. Known exception (T21): a new issue on a public repository.
The pull-request rows use the open fixture pull request in `shelter-me` (`PROBE_CONTROL_PULL=6`, T22); keep it open.

### Phase 1. The shell's token (P1, P2, P3)

1. `server/github-app.ts`, `generateInstallationToken`: when `permissions` is given, non-empty and every value is `"read"`, check GitHub's reply before
   `tokenCache.set`. Refuse when the reply's `permissions` is missing, not an object or empty, or when any level is not `"read"`.
2. Same function: a new option `expectRepository: "owner/repo"`. When given, refuse unless the reply lists exactly that `full_name` (case-insensitive).
   Add `repositories` to `GitHubInstallationTokenResponse`. Copy only this check from `mintScopedInstallationToken`, not its fork refusal. Lowercase the option and
   add it to the cache key, so a token cached without the check is never served for a request with it. The unscoped key stays the bare id.
3. A refusal revokes the token when the reply holds one (`void revokeInstallationToken(token)`), reports unless `quiet`, and throws. The report passes null first, feature
   `github-app`, op `installation-token-scope-mismatch`, `cause` (`permissions_missing`, `level_not_read`, `repository_mismatch`) in `tags` and `extra`; `extra` also has the
   installation id, permission keys and levels, and the number of repositories returned, never a name. Requests that use neither check behave as before.
4. The thrown mint errors carry `mintStatus?: number` and `mintReason?: "http_error" | "readback_refused"`. Never `status` or `statusCode`: `failureExtra` in
   `server/cc-github-push.ts` reads those and would turn a passing mint failure into "reconnect GitHub". The messages stay byte-identical, because
   `classifyMintFailure` in `server/git-auth.ts` parses them. The function's own `generate-installation-token` report also passes null first, with the status as a tag.
5. `server/cc-dispatcher.ts`: add `CC_SANDBOX_TOKEN_PERMISSIONS` (`contents`, `issues`, `pull_requests`, `actions`, `checks`, `metadata`, all `"read"`), frozen.
   The mint passes it with `repositories: [connectedRepo]` and `expectRepository`. Without a parsed owner and name, mint nothing; if a repository URL is present but does not parse,
   send the `mint-gh-token` event with reason `repo_unparsed`, without the URL. On failure there is no token and no wider retry.
6. Same place: the `mint-gh-token` mirror passes null first. `tags` and `extra` both carry the HTTP status as a string and a closed reason (`http_error`,
   `readback_refused`, `repo_unparsed`, `other`), read with `typeof` checks; `extra` also carries the error class, user id and installation id. The fingerprint is op, reason and
   status, so archiving one kind cannot silence another. Correct the comment that says a warm cache serves this mint.
7. `server/agent-auth-env-vars.ts`: add `github` and `GITHUB_TOKEN` to the two legacy exclusion sets. `getUserServiceTokens` then skips the row before
   decryption, and `buildAgentEnv` drops the variable, for both runners. The same set feeds `OPENCODE_CREDENTIAL_ENV_VARS`, so `GITHUB_TOKEN` also becomes denied to
   sandboxed commands in every session; that is intended. Update the sets' "hosted OpenCode only" comment, the census comments, and the note under
   "## Connected Services" in `server/agent-runner.ts`. In `server/cc-dispatcher.ts`, make `delete serviceTokens.GITHUB_TOKEN` unconditional.

### Phase 2. The server's own git (P4)

1. `server/git-auth.ts`: export `GIT_READ_TOKEN_PERMISSIONS = { contents: "read" }`. In `gitWithInstallationAuth`, `args[0] === "push"` mints as
   today; anything else mints with that map. The default is read. The sealed push keeps `mintForSealedPush`.
2. `server/workspace.ts`: the pre-clone mint passes the same map, so it still warms the entry the clone uses.
3. `test/host-git-consumers-real-git.test.ts`: turn the mint mock into a spy, and let the two legacy-arm RESIDUAL rows also assert that the token was
   requested with `contents: read`. They stay residuals.

### Phase 3. The approved push (P5)

**Part A. Always ships.**

1. **The approved commit is the branch's own.** Extract the ref half of `readHead` in `server/approval/workspace-head.ts`, keeping every check (safe name, no symlink,
   `packed-refs`, containment). In `server/approval/gate.ts`, `github_push_branch` first requires a string, runs `validateBranchFormat` and refuses `main` and `master` with
   `rejectProtectedBranch`; then it binds the commit of `refs/heads/<branch>` in the workspace repository, where a worktree's branches also live. Never fall back
   to HEAD. The sealed push takes a commit id, so card, grant and push carry the same one.
2. **Refusals the agent can act on.** `gate.ts` throws a typed `PushBranchRefError` with a closed code, and `server/approval/gate-flow.ts` handles it beside `WorkflowRefError`; every other
   throw there becomes "do not retry in this conversation". `branch_not_found` and `branch_name_invalid` report `invalidInput` once as a warning. The missing-branch
   text: "There is no local branch with that name, so nothing was pushed and no approval was requested. Create it at the commit you want with
   `git branch <name> <commit>`, then call this tool once more." Every other code (unreadable or too large `packed-refs`, symlink, reftable, read error) reports `headReadFailed` once as an
   error and returns the unavailable text. "Not found" requires `packed-refs` to be absent or read in full. No event carries the branch name. Replace "workspace HEAD" in that op's
   message and in `APPROVAL_CONSUME_REJECTED_DENY`.
3. Update the tool description in `server/github-tools.ts` (a legacy push without a grant still sends HEAD; superseded by review ruling D2: it sends the named branch's tip, never HEAD), the comment in `server/approval/canonical.ts`, and the held-files line, which must tell
   the agent to create the local branch first.
4. **No push offer that cannot succeed.** When the shell's mint in the same session failed with 401, 403, 404, 422 or a read-back refusal (review ruling E2), the registrar makes one bounded
   `findRepoInstallation("customer", …)` call. `not-found` or a different installation: do not register, reason `installation-unauthorized`. `indeterminate`: do not register, transient reason. A
   renamed repository is declined too. The remedy named to the Owner is a check of the repository's name and the app's access on GitHub, because Disconnect deletes the workspace.
5. **One line per reason when the tool is missing**, from `heldLineRouteFromRegistration`. Classify the installation read whenever a repository is connected, not only when files are held.
   - Transient: try a new conversation.
   - Not available for this workspace: a new conversation will not change that.
   - Web access off: the Owner can switch it on in Settings and approve the push from a new conversation; with it on, `gh` in the shell stops working and private repositories cannot be read.
   - Installation problem: ask the Owner to check the repository's name and the Soleur app's access to it on GitHub. Do not suggest Disconnect without saying that it deletes this workspace,
     including unpushed branches and uncommitted files; offer the work as a patch first. Use the same wording in the `reconnect` case of `server/kb-sync-held-agent-line.ts`.

**Part B. Only with the owner's written acceptance (row P3).** One separate commit that nothing else depends on. Without the acceptance it becomes a follow-up PR linked to #12668.
Silence is not acceptance, and no agent can give it.

6. `server/cc-github-push.ts`: remove `entitled` from `ccPushPreconditionVerdict`, `not-entitled` from the reason unions and `ROUTE_OF_PRECONDITION`, the
   entitlement read from `resolveCcGithubPushRoute`, and `webEgressEntitled` with the `entitlement` degraded read from the registrar arguments and event.
7. `server/cc-dispatcher.ts`: update the registrar call. Reduce `HeldLineDegradedRead` to `"installation"`, and remove the entitlement check and the strict
   re-read from `classifyHeldLineDegradedReads`, its call and `heldLineUnattemptedReason`. `resolveWebEgressStrict` keeps its other callers.
8. `server/kb-sync-held-agent-line.ts`: drop `not-entitled` from `ROUTE_OF_REASON`, and the "web access off" line above.
9. ADR-309: the CLO's controller-decision text from `decision-challenges.md`, quoting the owner's own words.

`server/cc-github-read.ts` keeps its entitlement condition in both cases. The push runs in the server process and needs a fresh Owner approval for each commit.

### Phase 4. What the agent and the product say (P6)

Agent text:

1. Move `GH_403_PROMPT_DIRECTIVE` to a new module, `server/cc-github-shell-text.ts`: `test/approval/runner-census.test.ts` rejects an approval tool's name in
   the dispatcher's own code. Replace the "platform repairs and retries" text. New content:
   - Use shell access to GitHub for reading only, by design. If another section says this session has no GitHub access, that section wins.
   - A refused write is expected. Do not retry it, look for another credential or ask for a token.
   - Never open an issue from the shell, with `gh issue create`, `gh api` or a script, also when a skill says to. On a public repository GitHub may accept it, and the text is public at once.
     Give the text and the link instead. If one was created anyway, say so and give its link; do not say that nothing was posted.
   - A push or draft pull request refused at the start of a skill is not a stop: continue the local work, then ask for one push at the end.
   - Never report work as shipped when its last write was refused. Name the branch and the remaining step.
   - If a task needs a push and `github_push_branch` is not listed, say so before starting.
   - A 401 on a command that worked earlier means the shell's GitHub access expired. Do not retry. `github_push_branch` still works, and an approval counts only in this
     conversation, so finish any push here first. Then suggest a new conversation, or continuing here after about 15 minutes without activity.
   - Commit finished work to a named branch before reporting that a push waits or is not possible. A storage notice in the prompt wins over "Your changes are still in this workspace".
   - This section wins over a skill that requires a merged pull request. Stop after the approved push and the hand-off, say what is left, and do not print the skill's completion marker.
   - If a link does not open for the user, they can send it with the text to the workspace Owner.
   - Kept: report the literal output, do not guess at permissions, do not tell the user to re-consent.
   - The CPO's messages:
     - Push, tool listed: "The command line here can only read from GitHub, so nothing was pushed. I can ask the workspace Owner to approve pushing this branch instead."
     - Push, no tool: "I can't push from this conversation right now, so nothing was pushed. Your changes are still in this workspace."
     - Pull request: "I can't open pull requests from a web conversation yet. Your branch is on GitHub: open this link, paste the title and text below, and create the pull request there."
       Use it only after the tool said the branch was pushed, or a read showed it on GitHub. Otherwise: "I can't open pull requests from a web conversation yet, and your branch is not on GitHub, so there is no link to give you yet."
     - Merge: "I can't merge from a web conversation, so nothing was merged. When you're ready, merge it on GitHub here: [link]."
     - Issue or comment: "I don't create or change issues or comments on GitHub from a web conversation, so nothing was posted. Here is the text, ready to paste, and the link where it goes."
     - Workflow: "I can't start or re-run GitHub workflows from a web conversation, so nothing was started. You can do it on GitHub here: [link]. Tell me when it finishes and I'll read the result."
       Use the last sentence only when `gh` works or `github_read_ci_status` is listed. Otherwise: "Tell me the result, or paste the log, and I'll continue."

   Do not append it for the support persona, which has no shell.
2. `ccPushPromptAddendum`: the tool pushes the commit of the local branch it names, also when the work is in a worktree; do not move that branch while an approval is
   pending. Before asking: commit what belongs to the task, check that the branch and the HEAD of the directory you worked in are the same commit, and state the commit subject and
   changed paths in the chat, because the card does not show them. If the approval is pending, tell the user that the Owner has 24 hours, that approving does not push by itself, and
   that they should come back to this conversation and say so; then repeat the call with the same arguments. Never rebase, amend or squash commits already pushed; to resolve conflicts, merge the base branch, commit and ask for a new push. After a push, give
   `https://github.com/<owner>/<repo>/compare/<default>...<branch>` with a title and text to paste, or say the open pull request was updated. If pull requests cannot be read in this
   session, ask the user whether one is open. If `git fetch` does not work, say that the local base branch may be old before merging it.
3. `server/soleur-go-runner.ts`: `GH_AUTH_STATUS_GUIDANCE_DIRECTIVE` gains one sentence: "Use this token for reading only: pushes, pull requests, merges, workflow starts and comments are refused, and you must not open issues with it."
   `FAILURE_RECOVERY_FILE_ISSUE_DIRECTIVE` offers paste-ready issue text instead of `create_issue`, with the new-issue link when a repository is connected, and says not to open the issue from the shell.
4. `server/routine-authoring-directive.ts`: replace `gh pr create` with the approved push, the compare link and the paste text. Step 2 requires a local working
   tree and `github_push_branch`, not `gh`. If the push tool is missing, the agent says so before drafting.
5. `server/cc-github-read.ts`: "restores `gh`" becomes "restores read-only `gh`", in both places. In `server/cc-dispatcher.ts`, `GH_UNAVAILABLE_PROMPT_ADDENDUM` also says that package
   downloads may fail and that a renamed repository is a possible cause the Owner can check. Change the negative test assertions to the new phrase, or they can never fail.
6. `server/credential-broker/vend-agent-text.ts`: add "that shell access to GitHub is for reading only" and "that a refused write is expected and must not be retried" to the statements
   `BROKER_LIVE_PROMPT_ADDENDUM` replaces. Drop its automatic-retry phrase only if no other prompt still says it. Text only; the flag stays off.

Product text (sentences only, no new element):

7. `lib/web-egress-disclosure.ts`: `PUSH_DISCLOSURE` becomes the CLO's text: "While this is on and a session's web access is running, commands an
   agent runs in its sandbox have no stored credentials, so they can't push to git remotes or use stored API keys. If web access can't start for a
   session, that session runs as if this were off: it has no web access, and any GitHub credential Soleur gives its commands can read your connected repository but can't push to it. On a public repository, it can still open a new issue. An agent may still ask to push a branch to your connected repository through Soleur; nothing is pushed that way
   unless the workspace owner approves that push." `GH_DISCLOSURE` does not change. In the header comment, "keeps its credentials; see the #12197
   paragraph below" becomes "gets a GitHub credential with read permissions only; see the #12197 and #12668 notes below", and "it keeps its repository credentials
   and can push" becomes "since #12668 its GitHub credential can read the connected repository and cannot push, but can still open a new issue on a public repository".
8. `components/settings/connected-services-content.tsx`, page intro: "Tokens are encrypted with AES-256-GCM. Your agent sessions can use them; while
   a session's Agent web access is running, the commands it runs can't. Web conversations don't use a GitHub token stored here. If you stored one, you
   can remove it here, and revoke it on GitHub to cancel it."
9. `components/routines/routines-surface.tsx` and `components/tour/tour-steps.ts`: "opens a PR you approve", "opens a GitHub PR for review" and the
   tab footer's "you approve the PR" become text saying the Concierge prepares the change and gives the user a link to open the pull request.

### Phase 5. Seeing it in production (P7)

New pure module `server/bash-github-refusal.ts`: `classifyBashGithubRefusal(output)` reads at most the last 16 KB and returns `gh_permission_refused`, `git_push_refused` or null,
from the texts measured in Phase 0. `server/cc-dispatcher.ts` calls it beside `mirrorBashSandboxFailure` and sends one debounced warning per user and
code through the warning mirror that hashes the user id: feature `cc-dispatcher`, op `bash-github-refused`, tag `code`, user id, conversation id.
No command, output or repository name. It does not page. It does not see an issue that GitHub accepts. It is a usage signal, not a control: shell output can be forged, and the text is the same
for a missing read permission. The sandbox proxy's own `Forbidden`, a 401 and a 404 return null. The code goes in `tags` and `extra`, the ids only in `extra`.

Two rules in `infra/sentry/issue-alerts.tf`, each with `trigger_conditions = []` (lifecycle triggers would let an open issue swallow later events), one `all` group and the existing email action:

- `installation-token-scope-mismatch`: feature `github-app` and that op, `frequency_minutes = 65` (66 since the merge of `main` on 2026-12-30, which took 65).
- `mint-gh-token-refused`: feature `cc-dispatcher`, op `mint-gh-token`, tag `status` equal to `"422"`, `frequency_minutes = 1443`.

Check that both numbers are still free after every merge of `origin/main`. Regenerate `infra/sentry/alert-reference.json`, and add both rules to `infra/sentry/README.md` with a triage
paragraph that counts installation ids, not emails.

`scripts/followthroughs/readonly-shell-token-12668.sh` reads `SENTRY_ACTIONS_RO_TOKEN` through curl's stdin config, refuses xtrace, and makes one 10-second request for the 24-hour counts
per op. `--self-test` prints `READONLY_TOKEN_STATUS_OK` when the read works. The default mode exits 0 (no mismatch, no mint failure, at least one push-registration event), 1 (a mismatch), 5 (mint
failures to explain), 2 (no conversation yet) or 3 (read failed).

### Phase 6. Records and follow-ups

1. ADR, C4, register and attestation (sections below).
2. File the issues listed under Deferred work, and put the residual issue's number into the register text and ADR-050. File a tracker labelled `follow-through` with the directive that runs
   the status script 24 hours after deploy (`secrets=SENTRY_ACTIONS_RO_TOKEN`); the PR body refers to it.
3. Release note (CLO text): "In web conversations, the GitHub credential Soleur gives an agent's commands now has read permissions only, for your connected repository only. Reading, fetching, pulling and cloning still work. The credential can't push, open or merge pull requests, start workflows, or edit or comment on issues. On a public repository it can still open a new issue, which appears under the Soleur app's name. To publish a branch, the agent can ask for a push that the workspace owner approves. A GitHub token stored under
   Connected Services is no longer used in web conversations; you can remove it there and revoke it on GitHub."
   Without part B the CLO agent supplies changed wording for the sentence about publishing a branch, and for limb (iv) of the register text.
4. PR body: `Closes #12668`, the table of what stops working, the residuals, the Phase 0 output and `Ref #14893`.

## Files to Edit

Code, under `apps/web-platform/`:

- `server/github-app.ts`
- `server/github-tools.ts`
- `server/approval/workspace-head.ts`, `gate.ts`, `gate-flow.ts`, `ops.ts`, `canonical.ts` (comment)
- `server/observability.ts` (debounce key registry comment)
- `server/cc-dispatcher.ts`
- `server/agent-auth-env-vars.ts`
- `server/agent-runner.ts` (the prompt note under "## Connected Services")
- `server/git-auth.ts`
- `server/workspace.ts`
- `server/cc-github-push.ts`
- `server/kb-sync-held-agent-line.ts`
- `server/cc-github-read.ts`
- `server/soleur-go-runner.ts`
- `server/routine-authoring-directive.ts`
- `server/credential-broker/vend-agent-text.ts`
- `lib/web-egress-disclosure.ts`
- `components/settings/connected-services-content.tsx`
- `components/routines/routines-surface.tsx`
- `components/tour/tour-steps.ts`
- `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `infra/sentry/README.md`

Tests, under `apps/web-platform/test/`:

- `github-app-token-scope.test.ts`, `github-app-find-installation.test.ts` (its read-only mint replies need a `permissions` field), `github-app-token-hardening.test.ts` (null-first report)
- `cc-dispatcher-real-factory.test.ts`. A prototype turned 13 tests red here. They need a repository URL: AC1, AC4, T2d (also inverted, plus "another stored token still arrives"), A4 "GitHub-egress dispatch", item1d
  (connected repository), item1e, "posture log emits boolean-only payload", "token dispatch does NOT carry…", three S-N2 askpass rows, "workspace capture" and "off (flag 0, connected, token minted)", whose cause is not
  yet known. Its GitHub mock also needs a `findRepoInstallation` export
- `cc-dispatcher-gh-403-directive.test.ts`: import the moved constant and assert it is not empty, or its negative checks run on an empty string; one row per persona replaces "unconditionally"
- `cc-dispatcher-held-line.test.ts`
- `opencode-credential-gauntlet.test.ts`: `GITHUB_TOKEN` is denied but not injected by a route; subtract it by name and keep the set equality
- `server/cc-dispatcher-bash-sandbox-mirror.test.ts` (reads the moved constant from the dispatcher source)
- `credential-broker/a1-env-parity.test.ts` (three rows need a repository URL), `credential-broker/vend-agent-text.test.ts`
- `agent-env.test.ts`, `agent-runner-tools.test.ts`, `agent-runner-query-options.test.ts`, `agent-sandbox-credential-deny.test.ts`, `web-egress.test.ts`
- `git-auth.test.ts`, `workspace-auth-preflight.test.ts`, `host-git-consumers-real-git.test.ts`, `census-git-push-sites.test.ts` (new row `server/git-auth.ts push cmp`)
- `cc-github-push.test.ts`, `cc-github-read.test.ts`, `cc-github-read-prompt.test.ts`, `kb-sync-held-agent-line.test.ts`, `settings-page-held-files.test.tsx`
- `approval/gate-deps.test.ts` (pins the push to HEAD today), `approval/gate-flow.test.ts`, `sentry-git-data-pin-fault-alert-op-contract.test.ts` (pins the README rule count)
- `approval/tools-census.test.ts`, `approval/cc-push-boundaries.test.ts`, `approval/cc-push-gate-flow.test.ts`, `approval/workspace-head.test.ts`
- `approval-guard1-mutation.test.sh`: re-anchor GD12 and GD13, update the kill titles, add the Guard 4 mutations, retile the rows and run `--check-anchors`
- `soleur-go-runner-gh-auth-status.test.ts`, `soleur-go-runner-narration.test.ts`, `server/routine-authoring-directive.test.ts`
- `web-egress-toggle.test.tsx`

The changed sentences in the settings, routines and tour components have no test today; add one text assertion for each. Test changes that only follow from Phase 3 part B (the entitlement rows in
`cc-github-push.test.ts`, `cc-dispatcher-held-line.test.ts`, `kb-sync-held-agent-line.test.ts`, `settings-page-held-files.test.tsx` and `approval/tools-census.test.ts`) belong to its commit.

The retiled mutation rows are pinned in `.github/workflows/ci.yml` and `.github/workflows/main-health-monitor.yml`, `scripts/test-all-webplat-gate.test.sh`,
`plugins/soleur/test/main-health-monitor-workflow.test.sh` and `plugins/soleur/test/scripts-shard-totality-mutations.sh`. Change all five together.

Repository test: `plugins/soleur/test/preflight-discoverability-test.test.ts` (raise `BASELINE_DECLARED_PROBES` by one, with the placement, truth and
no-substitute note; re-check at the last rebase).

Records:

- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
- the ADR-050 file in the same directory
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/legal/article-30-register.md`

## Files to Create

- `apps/web-platform/server/bash-github-refusal.ts`
- `apps/web-platform/test/bash-github-refusal.test.ts`
- `apps/web-platform/server/cc-github-shell-text.ts`
- `apps/web-platform/test/sentry-installation-token-alert-op-contract.test.ts`
- `scripts/followthroughs/readonly-shell-token-12668.sh` and its `.test.sh`
- `apps/web-platform/scripts/spike/probe-readonly-installation-token.ts`
- `knowledge-base/legal/audits/2026-12-counsel-review-12668.md` (the CLO agent writes the verdicts at the final head)

## Open Code-Review Overlap

106 open `code-review` issues checked against the files above.

- #3243 (split `cc-dispatcher.ts` into modules) and #3242 (`tool_use` event lacks the raw name): acknowledge. Structural concerns with their own cycle.
- #2246 (low-severity polish naming `github-app.ts`): acknowledge. Unrelated to minting.
- #14878 (hosted chat loses a status line; names `soleur-go-runner.ts`): acknowledge. This plan only changes prompt text there.
- #14135 (`deleteWorkspace` message count; names `workspace.ts`): acknowledge. Different function.

## Architecture Decision (ADR/C4)

### ADR

- **Amend ADR-309** (dated addendum, status unchanged): the shell's token has read permissions only and is limited to the connected repository. GitHub refuses its pushes, pull requests, merges and workflow starts, which closes the "Third residual (open, cc only)". New residual: GitHub accepts a new issue on a public repository from any installation token (#15000). `create_issue` is not an Owner-approved tool, so the Owner-only rule is not affected. It replaces item 10 (the Bash lane) and "the push is of the workspace HEAD commit": the approved push now binds the named branch's commit.
  Only with part B does it also replace registration condition 1(c) and the forwarder dependency in items 8(a) and 12, and record the owner's decision on item 11.
  Rejected alternatives: more command patterns, withholding from members only, the uncached scoped mint, a runtime flag.
- **Amend ADR-050** (short addendum, host-git arm): non-push server git uses `contents: read`; a filter or merge driver running as the server's user stays open, with the new issue's number.

No new ADR: the approval architecture does not change (CTO).

### C4 views

All three model files were checked for actors, systems, stores and access relationships. No new actor, external system or store appears: GitHub, the
web application, the engine and the approval store are modelled. Two edge descriptions in `model.c4` change:

- `engine -> github "Git operations and CI"` becomes: shell commands read the connected repository with an App installation token that has read permissions only; pushes go through an Owner-approved tool in the web application (ADR-309). GitHub still accepts new issues on public repositories from that token.
- `webapp -> github`: add the server's git clone, pull and fetch with a `contents: read` token, and the Owner-approved push.

`views.c4` and `spec.c4` need no edit; both ends of each edge already render. Check with `plugins/soleur/test/c4-count-parity.test.sh`,
`apps/web-platform/test/c4-code-syntax.test.ts` and `c4-render.test.ts`.

### Sequencing

The decision is true on deploy, so the addenda ship in this PR.

## Observability

```yaml
liveness_signal:
  what: "Sentry info event feature=cc-push-registration tag reason=registered, sent when a connected web conversation starts with the push tool. It proves conversations ran, not that the mint succeeded; a failed mint has its own event"
  cadence: "per conversation start"
  alert_target: "none; read on demand and in the post-deploy check"
  configured_in: "apps/web-platform/server/cc-github-push.ts"

error_reporting:
  destination: "Sentry web-platform project via SENTRY_DSN"
  fail_loud: "op=mint-gh-token and op=installation-token-scope-mismatch error events, with the HTTP status as a tag or the permission levels in extra"

failure_modes:
  - mode: "The read-only mint is refused (permission not accepted, repository renamed), so gh is dead in the conversation"
    detection: "Sentry op=mint-gh-token with tag status (layer 2, pino and Sentry mirror)"
    alert_route: "new Sentry rule for status 422, one email a day at most; the first error of a new issue may also email once through Sentry's default workflow"
  - mode: "GitHub returns a wider token than requested"
    detection: "Sentry op=installation-token-scope-mismatch; the token is never used and its revocation is requested (layer 2, pino and Sentry mirror)"
    alert_route: "new Sentry rule, email on any event"
  - mode: "Users keep hitting the read-only limit, or a read permission is missing"
    detection: "Sentry warning op=bash-github-refused, tag code, sent from the shell's own tool result (layer 2, pino and Sentry mirror)"
    alert_route: "no page; read on demand"
  - mode: "The push tool does not register"
    detection: "Sentry ops cc-push-flag-resolve, cc-push-default-branch-resolve, cc-push-registration-failed and the new cc-push-installation-check (tag cause) (layer 2, pino and Sentry mirror)"
    alert_route: "no dedicated rule; read on demand"
  - mode: "The approved push names a branch that is missing or unreadable"
    detection: "Sentry op=approval-invalid-input or op=approval-head-read-failed, tag reason (layer 2, pino and Sentry mirror)"
    alert_route: "no dedicated rule; the agent is told in the tool result"
  - mode: "The read-only mint for the server's own clone, pull or fetch fails"
    detection: "Sentry op=generate-installation-token, tag status (layer 2, pino and Sentry mirror)"
    alert_route: "no dedicated rule; read on demand"

logs:
  where: "Better Stack web-platform source: the 401 retry warning and the mint failure error. The 'Minted installation token' line is info level and stays in the container journal"
  retention: "30 days in Better Stack"

discoverability_test:
  command: "bash scripts/followthroughs/readonly-shell-token-12668.sh --self-test"
  expected_output: "READONLY_TOKEN_STATUS_OK"
  credentials_required: "SENTRY_ACTIONS_RO_TOKEN (event:read), or SENTRY_ISSUE_RO_TOKEN from Doppler soleur/prd bound to that name - the refusal and mint events exist only in Sentry, so no unauthenticated probe can show them"
```

The sandbox cannot be inspected from outside, so `bash-github-refused` is read from the shell's own result.

## Infrastructure (IaC)

Two `sentry_alert` resources in the existing root `apps/web-platform/infra/sentry/`, applied by `.github/workflows/apply-sentry-infra.yml` on merge. No new provider,
secret, host or downtime. Each needs a distinct `frequency_minutes`, because Sentry drops exact duplicates; the rule tests pin op names to the code.

## Encryption Posture

The plan adds no store, no connection and no crypto, TLS or SSH setting. The section exists because a `.tf` file changes. The one connection the token travels over
already exists and does not change:

```yaml
at_rest: []   # nothing new is stored; the token cache stays in process memory
in_transit:
  - connection: "web-platform server and sandbox -> api.github.com and github.com (existing)"
    enforced_at: "apps/web-platform/server/github-app.ts (https://api.github.com); git remotes use https://github.com"
    tls: "https / TLS 1.3 negotiated"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "vendor-blocked"
    pqc_evidence: "openssl s_client offering X25519MLKEM768 on 2026-12-30: both hosts chose X25519; the weekly provider probe from #13768 tracks it"
    does_not_defend: "a token copied out of the sandbox: it can read the connected repository until it expires"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — The shell's credential is requested read-only

**Property.** Every GitHub credential placed in a web conversation's environment was requested with read permissions only, for the connected repository only.

**Assembly.** The environment has one funnel, `buildAgentEnv`. Two inputs can carry a GitHub credential: `ghToken`, from the single mint in
`realSdkQueryFactory`, and the service-token map from `getUserServiceTokens`, filtered by `ALLOWED_SERVICE_ENV_VARS`. The factory test checks the one mint
request and the arguments given to `buildAgentEnv`; `agent-env.test.ts` and `agent-runner-tools.test.ts` check the resulting variables.
The earlier runner passes no `ghToken` (pinned). `AGENT_ENV_ALLOWLIST` is pinned as a full literal in `a1-env-parity.test.ts`. A credential for another service that itself
leads to GitHub, such as Doppler, is outside this property.

**Threat model.** Accidental drift by a later change. Accepted: a token the user pastes into the chat or commits; tokens issued before the deploy, for up to one hour; new issues on public repositories, which GitHub accepts whatever the permissions (T21).

The test compares the request with a literal six-key object, not with the constant. Every mint-failure test sets a repository URL and asserts exactly one mint call; "item1d: mint failure" and
"fail-closed: mint failure" would otherwise pass without reaching the mint.

**Mutation matrix** (`cc-dispatcher-real-factory.test.ts` unless named):

| # | Mutation | Expected |
|---|---|---|
| 1 | Change one permission level to `write` | RED |
| 2a | Drop `repositories` from the mint | RED |
| 2b | Drop `expectRepository` from the mint | RED |
| 3 | On mint failure, retry without permissions | RED |
| 4 | Add a second, unscoped mint after the first and pass it as `ghToken` | RED |
| 5a | Remove `GITHUB_TOKEN` from the exclusion set | RED (`agent-env.test.ts`) |
| 5b | Remove `github` from the provider exclusion set | RED (`agent-runner-tools.test.ts`, row decrypted) |
| 5c | Make the cc `delete` conditional again | RED (T2d) |
| 6 | Harness: the fixture never reaches the mint (no installation) | RED (the suite asserts one mint call) |
| 7 | Must pass: a different connected repository and installation | GREEN |

### Guard 2 — A read-only request never yields a wider token

**Property.** When every requested permission is `read`, no token whose reply shows another level, or no levels, is returned or cached; the same holds for a reply naming another repository than the expected one.

**Assembly.** All cached installation tokens pass through `generateInstallationToken` and its single `tokenCache.set`. The check sits before that line
and is derived from the request, so no caller opts in. The repository check runs in the same place when `expectRepository` is given.

**Threat model.** Accidental drift, or an unexpected GitHub reply. Accepted: a reply that misstates its own levels.

The fetch mock answers by method and URL, so the revoke call cannot consume the next mint reply. Refusals are asserted by `mintReason`, not by a bare throw.

**Mutation matrix** (`github-app-token-scope.test.ts`):

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the check | RED |
| 2 | Move the check after `tokenCache.set` (the second call then returns the refused token) | RED |
| 3 | Check only the first returned permission; the reply has `contents: read` then `issues: write` | RED |
| 4 | Treat a missing or empty `permissions` field as acceptable | RED |
| 5 | Drop the revoke call | RED |
| 6 | Skip the repository check; the reply names the same repository under another owner | RED |
| 7 | Leave `expectRepository` out of the cache key | RED |
| 8 | Must pass: a mixed read and write request, and an unscoped one, with write in the reply | GREEN |

### Guard 3 — Server git other than push is read-only

**Property.** `gitWithInstallationAuth`, the only server code that gives a git child an App token in a customer workspace, requests a write-capable token only when the verb is `push`, in all three forms.

**Assembly.** Every server git call with an App token in a customer workspace goes through `gitWithInstallationAuth`; the choice is made once, from `args[0]`, with read as the
default. The test runs one case per verb in use and one invented verb.

**Threat model.** Accidental drift. Accepted: code running as the server's user through a git filter (#14999); git children that carry no token are outside this property (host-git census).

Each verb asserts exactly one mint call and then its arguments, because "no options" also holds when nothing was minted.

**Mutation matrix** (`git-auth.test.ts`; row 4 in `workspace-auth-preflight.test.ts`, with a named spy):

| # | Mutation | Expected |
|---|---|---|
| 1 | Mint unscoped for every verb | RED |
| 2 | Turn the default round: a list of read verbs, write otherwise | RED (invented verb) |
| 3 | Request read for `push` | RED |
| 4 | Leave `workspace.ts` minting unscoped before the clone | RED |
| 5 | Harness: the fixture never mints | RED |
| 6 | Must pass: hardened and plain forms of `fetch` | GREEN |

### Guard 4 — The approved push carries the named branch's commit

**Property.** The commit in the push is the tip of the local branch named in the request; when the approval queue runs, it is also the commit on the card and in the grant.

**Assembly.** One place binds the commit: the `github_push_branch` case of `resolveServerDerived` in `server/approval/gate.ts`. The sealed push takes its commit only from the grant.
Without the queue, the earlier runner's `pushBranch` reads the tip of the named branch itself and refuses when it cannot (review ruling D2).

**Threat model.** Accidental drift, and an agent that plants an odd ref. Accepted: the agent can write any commit to the branch, and the Owner sees the branch and commit id, not the changes
(ADR-309 item 11; CTO ruling T19, new issue).

`approval/cc-push-gate-flow.test.ts` ("a worktree commit is the one on the card, in the grant and in the push") checks the whole path to `pushBranch`. The fixture uses a real `git worktree add`. The unborn-HEAD test in `gate-deps.test.ts` changes to
expect `branch_not_found`.

**Mutation matrix** (rows 1, 2, 5 and 7 in `approval/gate-deps.test.ts`; rows 3, 4 and 6 in `approval/workspace-head.test.ts`):

| # | Mutation | Expected |
|---|---|---|
| 1 | Read HEAD instead of the branch, with a worktree branch ahead of the root | RED |
| 2 | Fall back to HEAD when the branch is missing | RED |
| 3 | Follow a ref file that is a symlink to another ref inside `.git` | RED |
| 4 | Skip `packed-refs` | RED |
| 5 | Skip the name checks, with local `main` and `.x` refs present (expects `branch_name_invalid`) | RED |
| 6 | Report an unreadable `packed-refs` as "not found" (code and severity asserted) | RED |
| 7 | Must pass: HEAD already on the named branch | GREEN |

## Attack surface

The first table under Research Insights lists how a credential could reach the shell. The ways left to write to GitHub from a conversation are:

- `github_push_branch`: needs the Owner's approval of the exact commit id. The card does not show the changes. An approved push can start the repository's own workflows, which may write with their own credentials.
- Knowledge-base sync: `knowledge-base/` content written in a web conversation can reach the default branch, without an approval, when a later legacy session ends. It is limited to that directory. Unchanged.
- `edit_c4_diagram`: flag-gated, server-side, limited to one directory. Unchanged.
- The credential broker: off. Unchanged.
- A planted git filter or merge driver running as the server's user, and workspace git config during the legacy Owner-approved push: open, in the new issue. In the CLO's words: "The server's own read token covers every repository of the installation. A git filter planted in the workspace
  could run as the server's user, use that token to read them, and reach whatever else that user can. The isolated git directory proposed in #14999 is meant to close this; until it ships and
  is tested, the route is open."
- A new issue on a public repository, with the shell's own token: open, in its own issue (#15000). No permission choice prevents it. It can publish content from a private repository, and it can start workflows
  that listen for issues. Measured on a public repository of the installation, also with a token for another one. Public repositories outside the installation are not measured; assume they are reachable.

## GDPR and legal

The CLO ruled that no public legal document changes, no terms version bump and no email are needed. In `knowledge-base/legal/article-30-register.md`,
make three insertions with the CLO's exact text from `decision-challenges.md` (rows L3a to L3c). Limb (iv) of L3b holds only with Phase 3 part B; without it the CLO agent supplies the changed text. The new Sentry event is covered by PA-8 (c)(iii) as long as the
user id is hashed and no output, repository name or raw error is attached.

Added merge condition 7 (CLO, 2026-12-30): the public-issue exception has its own issue, whose number is in the register, and is listed in the PR body, "Attack surface" and the ADR addenda. The shell
directive names the exception and tells the agent not to use it, but to offer the text to paste.

Merge conditions (CLO): the legacy runner also stops receiving the stored token (Phase 1.7); a failed mint, or one for another repository, gives no token (Phases 1.2 and 1.5); strings, test
literals and register entries ship together; the residual issue exists and its number is in the register; ADR-309 is marked; the CLO checks the final
code and `knowledge-base/legal/audits/2026-12-counsel-review-12668.md` ends in DISCHARGED.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO: go. Phases 1 to 4 ship together, except Phase 3 part B, which needs the owner's decision. Rulings are in `decision-challenges.md`.

### Legal

**Status:** reviewed
**Assessment:** CLO: may merge once the conditions above are met. Exact text supplied.

### Product/UX Gate

**Tier:** advisory
**Decision:** auto-accepted (pipeline)
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO signed off with conditions: correct the texts that become false (Phase 4), warn when no push tool exists, and make skills stop honestly. The two
`.tsx` files change existing sentences only. `ui-surface-terms.md` excludes pure copy changes with no layout change, and the CPO ruled that no
wireframe is needed. The design for the routines page is `knowledge-base/product/design/routines/routines-management.pen`; this plan does not alter it.

## Deferred work

Each is filed as a GitHub issue in Phase 6.

- **Server git runs filters and merge drivers planted in the workspace, as the server's user**, and the legacy Owner-approved push sends a write token
  through workspace git config. Fix direction: an isolated git directory for pull and fetch, as the cc push has, with tokens limited to the connected repository taken from the database. Labels `type/security`, priority p1-high. Related: #12945, #12814.
  Re-evaluate: before any wider rollout of autonomous mode.
- **Show the commit subject, author and changed paths on the push card**, read by the server and labelled agent-authored (ADR-309 item 11). Priority p1-high. The owner's acceptance, if given, ends when it ships and at the latest on 2027-02-28.
- **Count worktree branches in the held-files number and in the Disconnect warning.** Today only HEAD and set-aside branches count, so Disconnect can delete unpushed work without a specific warning.
- **Retire the stored GitHub token in Connected Services**: nothing uses it after this PR. Stop accepting new ones, decide on deletion, and show a note on the card.
- **#12571**: comment that this change narrows the wording gap about failed web-access starts and does not close it. The CLO also asks to record there that Privacy Policy 5.10 names the
  conversation id only for browser reports.
- **Breach-register determination** for the past write token: the CLO agent's own issue, opened before the merge, decided by 2027-01-13.
- **#13946**: comment that broker notice `b11-v4` describes the old failed-start wording, to fix before any broker flag-on.

**The shell's token can open issues on public repositories (#15000).** Fix direction: the credential broker, so no GitHub token is in the sandbox. First steps: measure a public repository of ours outside
the installation, and the other actions GitHub may open to readers (reactions, discussions, reviews). If a repository outside the installation is reachable, the CLO rules on Terms 3a.2 and 3a.7.
Labels `type/security`, priority p2. Re-evaluate: before any broker flag-on, or at the first report of an unwanted issue.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "The command-line sandbox gets a read-only GitHub token." | Phase 1 | mapped |
| 2 | "Merges in scope: gh pr merge and the REST merge call, as well as push, PR creation and workflow dispatch." | Phase 1; Phase 0 row 4 | mapped |
| 3 | "The plan must say what those sessions do instead." | What stops working; Phase 3 | mapped |
| 4 | "Check every other place a write-capable token reaches the sandbox" | Research Insights table; Phases 1.7 and 2 | mapped |
| 5 | "server-side code (session sync, end-of-turn push, bootstrap) sharing the token or cache that needs write" | Research Insights; Guard 3 | mapped |
| 6 | "read-only and write tokens for the same installation must never be served for each other" | Research Insights, Cache; Guard 2 | mapped |
| 7 | "Check what else the agent does with the token needing write ... and state plainly what stops working." | What stops working | mapped |
| 8 | "PR body uses \"Closes #12668\"" | Phase 6.4 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 0 and probe script | — | inferred — justification: GitHub does not document the refusal codes; a wrong guess kills `gh` for every user |
| Phase 1, items 1 to 6 | asks 1, 2, 6 | asked |
| Phase 1, repository limit | — | inferred — justification: the CTO ruled it in because the shell can read repositories the member may not have access to |
| Phase 1, item 7 | ask 4 | asked |
| Phase 2 | asks 4, 5 | asked |
| Phase 3, items 4 and 5, and part B | ask 3 | asked |
| Phase 3, items 1 to 3 | — | inferred — justification: without it the push that replaces the shell push sends the wrong commit for work done in a worktree |
| Phase 4 | ask 7 | asked |
| Phase 5 | — | inferred — justification: the observability rule requires a signal from surfaces we cannot inspect |
| ADR, C4, register, attestation | — | inferred — justification: repository rules and the CLO's merge conditions require them in this PR |

### Split Assessment

- Subsystems touched: 5 — apps/web-platform, apps/web-platform/infra/sentry, scripts, plugins/soleur/test, knowledge-base
- Planned files: 80 | Estimated changed lines: 1700
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. All three thresholds are crossed; more than half of the files are tests that pin the changed behaviour. The CTO ruled one PR, with Phase 3 part B as the only separable commit.

## Acceptance Criteria

### Before merge

- [x] AC1. `phase0-probe.md` shows every installation of the production customer App holding the six keys and every read working. Push, pull request creation, merge and workflow dispatch are refused to the read-only token: 403, `FORBIDDEN` for GraphQL, or git's own refusal for a push. Every other tested write is refused too, with one named exception: a new issue on a public repository (T21). Merge, comment, `createPullRequest`, `mergePullRequest` and `enablePullRequestAutoMerge` were run against the open pull request in `shelter-me`; the write-scoped control was not refused for lack of permission, and the pull request stayed open and unmerged. Rows without a control (`git push`, `createIssue` on the private repository) are listed as such with GitHub's literal answer. The old-name mint is listed as not measured; AC4 covers it.
- [x] AC2. In the real-factory test, a connected conversation makes exactly one mint, with the six keys at `read` and `repositories` and `expectRepository` naming only the connected repository, and passes that token to `buildAgentEnv`.
- [x] AC3. When that mint fails, the conversation starts with no GitHub variable, and the mirror call has `null` first with status and reason as tags. With the error thrown by the real `generateInstallationToken`, a mint 401 during the default-branch lookup stays `default-branch-unresolved`.
- [x] AC4. A read-only request answered with a `write` level, with no or empty `permissions`, or with a same-named repository of another owner throws, revokes the token and caches nothing. Other requests behave as before.
- [x] AC5. With a stored GitHub token, `GITHUB_TOKEN` is absent from both runners' environments, the row is never decrypted, and the legacy "Connected Services" prompt list does not name GitHub. Other stored tokens still arrive.
- [x] AC6. `gitWithInstallationAuth` requests `contents: read` for clone, pull, fetch, ls-remote and an unknown verb, and an unscoped token for each push form.
- [x] AC7. When the push tool does not register, the prompt gives the line for that reason, and no line suggests Disconnect without naming the loss. After a refused mint and an installation that does not own the repository, the tool does not register.
- [x] AC8. One test in `approval/cc-push-gate-flow.test.ts`, with the real `resolveServerDerived`, carries a worktree commit through card, grant and push. A missing branch is refused before a card exists, with the exact text above and one warning event; an unreadable or symlinked ref gives one error event; `main`, `master` and invalid names never reach a card.
- [x] AC9. Text tests pin the shell directive with the CPO's messages, the push addendum, the routine directive without `gh pr create`, the failure directive without `create_issue`, and the CLO's strings. A prompt test per session kind (no repository, failed mint, web access running on a private repository, support) checks a listed set of required and forbidden phrases. For example, a session with no token never contains "can only read from GitHub", and only a session with the push tool offers the Owner's approval. The shell directive and the failure directive both forbid opening an issue from the shell.
- [x] AC10. The refusal classifier returns the right code for each measured text and null for ordinary output, reads only the last 16 KB (a match before that returns null), and its event carries no command, output or repository name.
- [x] AC11. Every mutation in the Guard Contract was run and gave the stated result, recorded in `guard-mutations.md` in the spec directory with row, test name and colour.
- [x] AC12. ADR-309, ADR-050, `model.c4` and the register are updated with the numbers of both residual issues where they apply, the C4 tests pass, the deferred issues exist, and the CLO attestation is committed and ends in DISCHARGED.
- [x] AC13. The PR contains Phase 3 part B if and only if row P3 in `decision-challenges.md` quotes the owner's acceptance. With part B: with web access off, or its read failing, and the approval queue on, `github_push_branch` registers and the Settings route is `available`.
- [ ] AC14. `npm run typecheck` in `apps/web-platform`, `npx vitest run` there on the listed test files (they span the `unit`, `repo-wide` and component projects) and CI's required `test` check on the pushed head pass.

### After merge

- [ ] AC15. After the production deploy, the Phase 0 command gives the same results.
- [ ] AC16. The follow-through tracker's run of `scripts/followthroughs/readonly-shell-token-12668.sh`, 24 hours after deploy, shows no `installation-token-scope-mismatch` event, and each `mint-gh-token` event is listed in the tracker with status, reason and cause.

## Test Scenarios

- Given a member's web conversation with web access off, when the agent runs `gh pr merge`, then GitHub refuses, nothing is merged and the agent gives the merge message.
- Given the same conversation with work committed in a worktree, when the agent asks to push, then the Owner sees that commit, and only that commit is pushed.
- Given a connected repository that was renamed, when a conversation starts, then it has no GitHub token and says GitHub is unavailable.
- Given a branch with an open pull request, when the agent adds commits and pushes again, then it asks for a new approval without rewriting history.
- Given a member whose Owner approves after 20 minutes, when the member says so in the same conversation, then the agent repeats the call and the branch is pushed without a second card.
- Given an expired shell token while an approval is pending, when the agent meets the 401, then it finishes the push before it suggests a new conversation.
- Given an unpushed worktree commit and an installation that lost the repository, when the user asks to publish, then the agent does not suggest Disconnect without naming the loss.
- Given an older local branch with the requested name and the new work elsewhere, when the agent prepares a push, then it finds the difference before asking.
- Given Agent web access off and no owner decision, when the user asks for a push, then the agent says what the Owner can switch on and what that costs.
- Given the approval queue off, when the user asks for work that needs a push, then the agent says it cannot publish before it starts.
- Given `one-shot` in a web conversation, when its first push is refused, then it goes on with the local work, and at the end it says what is left instead of claiming a merged pull request.

## Risks

- **A read endpoint needs more than its documented permission.** Phase 0 finds it before coding.
- **A renamed or deselected repository loses `gh`,** and so does a session on a kept installation that does not own the repository, including public reads and package downloads. The agent says so; the mint event carries the status.
- **The approved push changes which commit it binds.** This touches the approval gate, so Guard 4 covers it and the CTO ruled the design.
- **More pushes wait for an Owner.** Intended. An absent Owner delays publishing, an approval does not push by itself, and it expires after 24 hours.
- **Without the owner's decision, sessions with web access off cannot push at all.** The owner accepted this cost on 2026-12-28; the agent names the way out and its price.
- **Rollback.** Revert the PR. This reopens the hole, so it needs the same urgency as the original fix.

## References

- Issue #12668, PR #14988, #14893, #12945, #12814, #12571, #13946
- ADR-309, ADR-050, ADR-278, ADR-325
- `knowledge-base/project/specs/archive/20261230-193516-feat-one-shot-12668-cc-sandbox-read-only-token/decision-challenges.md`
- [GitHub: create an installation access token](https://docs.github.com/en/rest/apps/apps#create-an-installation-access-token-for-an-app)
