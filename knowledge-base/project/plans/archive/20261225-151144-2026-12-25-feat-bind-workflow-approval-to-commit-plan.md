---
title: "feat: bind github_trigger_workflow approvals to the commit the ref resolves to"
type: feat
date: 2026-12-25
slug: feat-bind-workflow-approval-to-commit
branch: feat-one-shot-14595-workflow-approval-commit-sha
issue: 14595
closes: 14595
epic: 9601
pr: 14681
lane: cross-domain
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: bind `github_trigger_workflow` approvals to the commit the ref resolves to

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed). No spec.md exists on this branch.

## Enhancement Summary

**Deepened on:** 2026-12-25. **Agents used:** plan review (TypeScript, simplicity, architecture, flow, design, advisor) and
the deepen pass (security, test design, observability, a consistency audit). Reviewers for other stacks (Rails, data
migrations, infrastructure) were not run: the plan has no such files.

Main improvements:

1. A failed start says how far the request got, so "may or may not have started" is said only when it is true.
2. One start shape on both paths; the lookup that could name another workflow's run is deleted.
3. A session stopped during the second read starts nothing, and the session limit cannot be passed by parallel calls.
4. Every refusal after an approval was used now reaches Sentry, and names stay out of logs and events.
5. The mutation table covers every consumer: 26 rows, with all derived floors worked out.

## Overview

An Owner who approves "start workflow X on `main`" today approves a name. If the branch moves before the run starts, a
different commit runs and the approved text and hash do not change. After this change:

1. The gate asks GitHub which commit the branch or tag points to, and puts that commit in the canonical action as a
   server-derived field. It is therefore in the keyed hash and in the stored request.
2. The Owner sees a COMMIT row on the card and a short commit in the inbox line.
3. Just before starting, the handler asks GitHub again. If the name points to another commit, or the question cannot be
   answered, nothing starts.
4. After starting, the handler reads the run back and reports the commit the run used.

GitHub starts runs by branch or tag name only. So step 3 and the start are two requests, and step 4 is what tells the
Owner about the interval between them. No text in this change says that a run is certain to use the approved commit.

One wording fix rides along in the postmerge skill. One PR, no migration, no flag change.

## Operator Holds

- Hold: Operator-authorizes: HARD STOP BEFORE MERGE: this changes what an approval covers. The PR is not merged and auto-merge is not armed without the operator's typed go.

## Limits carried from the brief

No production apply, workflow dispatch, flag flip or credential change. No secret reads; `doppler.json` is never opened.
No public security claim. Committed and public text states properties and residuals neutrally. Issues 14596, 9543 and
10196 are not touched. Local runs stay small; CI is the test gate. "Tenant integration (dev-Supabase)" is red on main for
a filed reason (14440).

## Problem Statement / Motivation

Issue #14595, split from #11534 by CTO ruling R11 (PR #14584). ADR-309, table under "Bound versus executed", records the
gap: "Ref-sha pinning needs a GitHub API call at gate time and is deferred (tracked)". Its trigger is treated as fired,
and the `approval-queue` flag is ON in production.

## Research Insights

### Premise Validation

- #14595, #11534, #9601 and #14440 are OPEN; PR #14584 is merged. The files and symbols the issue names exist on
  `origin/main` and are unchanged since this branch started.
- `collision-precheck.sh 14595`: only our own PR #14681. No open PR touches `server/approval/`, `github-tools.ts`,
  `github-api.ts`, `trigger-workflow.ts` or the mutation battery.
- The mechanism is the one ADR-309 deferred, not one it rejected.

### Property List

- P1. The commit a branch or tag pointed to when the approval was asked for is part of what the Owner approves.
- P2. The Owner can read that commit before deciding.
- P3. No start request is sent unless, immediately before it, the name was read to point to the approved commit.
- P4. After a start, the user can learn which commit the run used, or that this could not be confirmed.
- P5. If a commit cannot be established, no request is created and no run starts, within a bounded time.
- P6. One approval leads to at most one start request being sent.

### Cut List

- New hash version (P1): a bump makes every live request of all eight tools unverifiable (`view-model.ts` and
  `reattach.ts` compare the version). The changed field already changes the hash.
- New grant field (P3): `putGrant` in `gate-flow.ts` already forwards `derived?.headSha`.
- Migration: `canonical_action` is jsonb and the tool-name CHECK does not change.
- Cancelling a run whose commit differs: a second write nobody approved.
- Client component changes: the card draws rows generically and a 40-character code row already exists for pushes.

### GitHub behaviour (measured or cited 2026-12-25)

- Dispatch takes `ref` "a branch or tag name". The request has no field that pins a commit. Behaviour for a sha, for a
  `refs/...` name, and for a branch and a tag of the same name is not documented.
  <!-- verified: 2026-12-25 source: https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event -->
- With API version 2022-11-28 (the one `github-api.ts` sends), `return_run_details: true` makes the dispatch answer 200
  with `workflow_run_id`, `run_url` and `html_url`; without it the answer is 204 with no body.
  <!-- verified: 2026-12-25 source: https://github.blog/changelog/2026-02-19-workflow-dispatch-api-now-returns-run-ids/ and github/rest-api-description api.github.com.2022-11-28.json -->
- `GET /repos/{owner}/{repo}/actions/runs/{run_id}` has `head_sha`: "The SHA of the head commit that points to the
  version of the workflow being run." So the run's commit can be read back.
- One GraphQL call reads both namespaces and costs 1 point. Measured: `repository.ref(qualifiedName:)` with
  `refs/heads/X` and `refs/tags/X` returns null for a missing, partial, wrong-case or malformed name and for a raw sha.
  It returns `prefix` and `name` for an exact check. An annotated tag returns the `Tag` object and, one level down, the
  commit (`git/git` `v2.40.0`: tag object `d4ca2e31…`, commit `73876f48…`).
- REST alternatives are worse here: `git/ref/heads/X` answers 404 for the namespace that does not have the name, on
  every normal call, and `github-api.ts` logs a 404 at error level; `commits/tags/<annotated tag>` answered 422.
- Both App manifests already grant contents and actions write, which cover the reads and the dispatch.

### Code facts

- `gate.ts` `resolveServerDerived`: push returns `{repo, headSha}`; workflow returns `{repo}`. `CreateApprovalGateDepsArgs`
  has no installation id.
- `gate-flow.ts`: `ApprovalCanonicalError("invalid_input")` thrown by the resolver always yields the email-reply text; any
  other throw yields `APPROVAL_UNAVAILABLE_DENY`, which says not to retry in this conversation. The call is unbounded and
  runs before `reserveSlot`, so no slot is held.
- `github-tools.ts`: the workflow handler does not call `checkGrant`; the push handler does.
- `trigger-workflow.ts` reports `runs[0]` of the branch, which can be another workflow's run.
- `github-api.ts` `fetchWithRetry` sends a request up to three times on 5xx and transient errors, POST included.
  `githubApiPost` takes no signal; the backoff sleep ignores signals, so a deadline needs a race as well as a signal.
- `canonical.ts` `isHashableAction` does not re-check the schema of tool-call actions, so requests stored before the
  release still verify.
- `github_trigger_workflow` is registered only by `agent-runner.ts`. New Command Center conversations use the cc
  dispatcher, which builds the same gate deps but does not register this tool.
- `render-sink-scan.test.ts` pins every importer of `view-model.ts` and `render.ts`; a shared helper for old requests must
  live in its own leaf.

### Learnings applied

- `2026-10-29-hitl-approval-queue-the-fixes-were-the-defective-part-and-six-ci-guards-no-local-suite-selects.md`: run the
  sibling guards of the approval suites, not only the edited ones.
- `2026-10-06-a-dispatch-can-fail-after-its-approval-and-my-state-claim-was-my-own-earlier-action.md`: the gate refuses
  what the handler would refuse; texts say "may or may not" when the outcome is unknown.
- `2026-12-07-a-shape-row-anchored-on-the-effect-cannot-see-its-guard-disabled.md` and
  `2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`: rows mutate the condition, not only the effect.
- `2026-04-13-github-api-fetch-retry-undici-error-codes.md`: which network errors are retried.
- `2026-11-18-a-revocation-fix-closed-the-window-i-named-not-the-windows-between-grant-read-and-register.md`: name every
  interval, not only the one being shortened.

### Conventions

Reports pass `null` or a coded error, never a raw Error message (`ops.ts`). Failing tests first
(`cq-write-failing-tests-before`). Fixtures are synthesized. Anchors, not line numbers, in durable documents.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs, app_dirs=apps/web-platform): one server-component condition changes in
  `approvals/[id]/page.tsx`; no client component, no layout change.

Functional-overlap search in outside registries was not run. The in-repo search found no existing ref resolver to reuse.

## Proposed Solution

All decisions below are ruled; rulings are in
`knowledge-base/project/specs/archive/20261225-151144-feat-one-shot-14595-workflow-approval-commit-sha/decision-challenges.md`.

### 1. Resolver: `apps/web-platform/server/workflow-ref.ts` (new)

```ts
export const WORKFLOW_REF_DEADLINE_MS = 10_000;
/** The commit `ref` points to now. Throws WorkflowRefError; never returns a guess. */
export async function resolveWorkflowRefCommit(a: {
  installationId: number | null; owner: string; repo: string; ref: unknown; signal?: AbortSignal; deadlineMs?: number;
}): Promise<string>
```

- `ref` is checked first (a non-empty string within `TOOL_INPUT_CAPS`), because the gate calls this before the canonical
  parse. A name that starts with `refs/`, `heads/` or `tags/`, or that is 40 hexadecimal characters, is refused as well, even
  if such a branch exists: GitHub does not document how a dispatch reads those forms. A failure here is `ref_not_found`, with
  no network call.
- One GraphQL query through `githubApiPost`, variables only, never string-built, with `followRenames: false`. Each answer counts only if
  `prefix + name` equals the qualified name that was asked for.
- Exactly one of branch or tag must exist. Both present is `ref_ambiguous`, even when both point to the same commit,
  because either can move later and GitHub does not document which one a dispatch uses.
- Branch: the target must be a `Commit`. Tag: a `Commit`, or a `Tag` whose direct target is a `Commit`. The result must
  match `COMMIT_SHA_RE`.
- `repository: null` or any `errors` entry is a failed read, never "not found". GitHub's error text is not forwarded or
  logged.
- One deadline of 10 s covers the token mint, retries, the query and the body read. It is an `AbortController` with
  `setTimeout` (Vitest fake timers do not drive `AbortSignal.timeout`), joined with the caller's signal, plus a race on
  the joined signal. The timer and the listener are removed in `finally`. The shared backoff in `github-api.ts` ignores
  signals, so one sleep of at most 2 s can outlive the deadline; it sends nothing afterwards. "No timer left" is tested on
  the resolver's own timer only.
- The dispatched `ref` stays exactly the string that was approved.

`WorkflowRefError` sits beside `ApprovalCanonicalError` in `canonical.ts`, with a closed `code`: `ref_not_found`,
`ref_ambiguous`, `no_installation`, `github_timeout`, `github_failed`, `aborted`. `github_failed` requires a closed `stage`:
`http` (plus a numeric `status`), `rate_limit` (T34), `graphql`, `shape`, `transport`. Everything the transport throws is wrapped, token-mint
failures included (`transport`), and a `null` answer is `shape`. `aborted` or `github_timeout` is chosen by which signal
fired, the caller's first, never by the error that was thrown.

### 2. Transport: `github-api.ts`

`githubApiPost(installationId, path, body, method, opts?)` gains `opts.signal` (passed to the token mint and to
`fetchWithRetry`) and `opts.retry` (default true; `false` sends the request once). `githubApiGet` also passes its signal
to the mint; only callers that already give a signal are affected, and only their mint becomes bounded.

Two more options reuse what exists: `opts.scrub` is passed to `handleErrorResponse`, whose scrubbed mode reports the status
only, and `opts.redirect: "manual"` returns a 3xx as it is. The query and the start use `scrub`; the start and the run read
use `redirect: "manual"` (for `githubApiGet` that already implies scrubbing). So no ref, repository name or GitHub message
reaches a log or an event on these calls.

With `retry: false` only, a thrown error says how far the request got. One local variable holds the phase: `not_sent`, then
`sent` just before `fetchWithRetry`, then `accepted` after `response.ok`. A non-2xx answer keeps `GitHubApiError`; any other
throw is wrapped in an error with `phase`. Callers match by `name` and numeric `statusCode`, not by `instanceof`, as the
push handler does. All other callers are unchanged.

### 3. Canonical action and gate

- `canonical.ts`: the workflow spec's `server` becomes `z.object({ repo: nonEmpty, headSha: sha })`. `CANONICAL_VERSION`
  stays 1. The field reuses the name `headSha`: GitHub's own name for a run's commit, and the grant already carries it.
- `gate.ts`: `CreateApprovalGateDepsArgs` gains a REQUIRED `installationId: number | null` and an optional test seam
  `workflowRefSha`. The workflow case returns `{ repo, headSha }`; `create_pull_request` keeps `{ repo }`. The resolver is
  imported lazily, so the GitHub App code stays out of the module graph of every gate test. `agent-runner.ts` passes
  `installationId`; `cc-dispatcher.ts` passes `effectiveInstallationId`.
- `gate-types.ts`: `resolveServerDerived(toolName, snapshot, signal)`;
  the gate passes its session signal.
- `gate-flow.ts`: a `WorkflowRefError` picks its text and report from one `Record` keyed by `code`:

| Codes | Agent text (static) | Report |
|---|---|---|
| `ref_not_found` | "That is not a branch or tag name that can be used here. Nothing was started. If you passed a path that starts with refs/, heads/ or tags/, call once more with only the short name. Otherwise, ask the user for another branch or tag. A commit, or a tag that does not lead directly to a commit, does not work." | `approval-invalid-input` (warn), `stage: "bind"` and `code` |
| `ref_ambiguous` | "A branch and a tag share this name. Nothing was started. Ask the user to rename one or choose another." | same |
| `aborted` (or the session signal is aborted) | a session-ended text that says no new request was saved | none |
| `no_installation`, `github_timeout`, `github_failed` | "GitHub could not be reached or did not give a usable answer. Nothing was started. Tell the user they can ask again in a few minutes. If it keeps failing, they should check the GitHub connection in Settings." | `approval-bind-failed` (error) with `code`, `stage`, `status` in `extra` (`describeError` drops the last two) |

Any other throw keeps today's path. The email-reply text stays bound to `ApprovalCanonicalError`.

- The two texts that name only a push get the workflow case: `APPROVAL_CONSUME_REJECTED_DENY` ("for a push also the
  commit the server derives from the workspace HEAD, and for a workflow start the commit the branch or tag points to") and `APPROVAL_SESSION_FULL_DENY` (same; `TOO_MANY_DENY` in
  `permission-callback-platform-gate-expiry.test.ts` is a literal copy of it).
- `APPROVAL_PENDING_DENY`, which the agent reads after every late approval, gains (CPO wording): "For a workflow start, the
  approval also covers the commit the branch or tag points to. If that changes, a new request is needed."
- Dedupe, re-ask, consume and the grant need no code: they compare the hash, and the hash now contains the commit. An
  approval is reused only while the name still points to the approved commit.
- Notifications stay content-free (`notify.ts` unchanged).

### 4. Handler: `github-tools.ts` and `trigger-workflow.ts`

Order on the grant path: grant, session limit, re-resolve, start, read back.

1. `checkGrant(grants, github_trigger_workflow, args)`. `refuse` returns `grant_missing`.
2. A grant without a commit is refused with `ref_unverified`, with no network call. The schema prevents this state; the
   check stays because a comparison with `undefined` would answer `ref_moved`, which would be untrue.
3. A session slot is reserved in the same step as the limit check, before the network call. It is released at most once, in
   one `finally`, on every exit that is not charged, so parallel calls cannot share the last slot.
4. `resolveWorkflowRefCommit` runs again and is compared with the commit in the consumed grant, never with tool input.
   Another commit, `ref_not_found` or `ref_ambiguous` is refused with `ref_moved`. Any other failure is refused with
   `ref_unverified`. No start request is sent. `reportGrantRefused` gets an optional closed detail: `code` (`moved`,
   `no_commit` or the resolver's code), `stage`, `status`. The read has just minted the
   installation token, so the start normally uses a cached one.
5. The session's signal is checked just before the start is prepared; the token mint follows it (see "Session closes midway").
6. The start request carries `return_run_details: true` and is sent once.
7. The run named by the returned id is read: 10 s in total, up to three tries, repeated on 404 only; the time limit also ends a wait.
   The number of tries goes into the unconfirmed op.

The answers are checked before use. The run id is a positive safe integer before it enters a path. The run's own id and
`workflow_id` equal the returned id and the approved workflow, and `head_sha` matches `COMMIT_SHA_RE`.
Otherwise the result is "not confirmed" (`bad_shape`). A `status` that is not listed is shown as dispatched (T31). A link that is not an `https://github.com/`
URL of the approved repository becomes `null`.

New members of `GRANT_REFUSED_REASONS`: `ref_moved`, `ref_unverified`, both 409, both reported once as
`approval-grant-refused`.

**Texts when nothing was started and an approval was used.** The review changed several of these texts (rulings P4, P5, T31);
`server/github-tools.ts` and `server/approval/grants.ts` hold the final wording, and a refusal by GitHub has its own two
endings there. Each is an opening plus an ending. The shared ending (CPO
wording) is used only when no start request was accepted or left unanswered:

> "The approval is spent, but the card still says this was released to you. Tell the user that no workflow was started. Do
> not call again unless the user asks. If they do, call with the same arguments: this asks for a new approval for the commit
> the name points to then."

| Case | Opening |
|---|---|
| `grant_missing` / `grant_error`, this tool only | see below |
| session limit | "The limit of workflow starts for this turn is reached, so nothing was started." |
| `ref_moved` | "The name no longer points to the approved commit, or it is now missing or shared by a branch and a tag, so nothing was started." |
| `ref_unverified` | "Which commit the branch or tag points to could not be confirmed, so nothing was started." |
| request not sent | "The start request could not be sent, so nothing was started." |
| 404, 422 | "GitHub refused the start, so nothing was started. The workflow may not exist on this branch or tag, may not allow manual starts, or may not accept these inputs." |
| 401, 403, 429 | "GitHub refused the start because of access or a rate limit, so nothing was started. The user can check the GitHub connection in Settings or try later." |
| other 4xx except 408, and 3xx | "GitHub did not accept the start request, so nothing was started. The repository may have been renamed or moved. The user can check the GitHub connection in Settings." |

The existing `grant_missing` text sends the user to a new conversation; new conversations do not have this tool, so this
tool gets its own text, without the shared ending, because of two parallel identical calls one can have used the approval:
"The approval could not be applied to this call, so this call started nothing. An identical call may have started a run. Tell
the user, and ask them to check the workflow's runs before asking again." (now with the sentences of P5). The other three grant-checked
tools keep theirs. The path without the approval flow uses the openings of the session limit and of the last four rows,
without the ending.

**Outcome of the start request, on both paths:**

| Outcome | Said | Session slot |
|---|---|---|
| not sent, 3xx, or 4xx except 408 | not started | not charged |
| sent without an answer, 5xx, 408 | "The workflow may or may not have started. " and the sentences of P5 on reading the runs | charged |
| accepted, but the answer could not be read | started, commit not confirmed (`bad_shape`) | charged |

**Result of a start on the grant path:** `{ runId, status, url, runCommit, note }`. `runCommit` is the value GitHub returned.
The stored approved commit is not repeated to the agent (CLO condition). `note` is one of three static
sentences (`NOTE` in `server/trigger-workflow.ts` holds the final wording, P4):

- same: "GitHub reports that this run used the approved commit. Tell the user."
- different: "GitHub reports that this run used a different commit than the approved one. Tell the user now and give them the run link. Do not start another run unless the user asks."
- not confirmed: "The run was started, but the commit it used could not be confirmed. Give the user the run link if there is one; otherwise point to the workflow's runs on GitHub. They can compare the run's commit with COMMIT on the card."

**When the approval flow did not run in the turn:** same single request with `return_run_details`, no commit check and no run
read; the result is `{ runId, status: "dispatched", url }` from GitHub's own answer. `runs[0]` and the `readCiStatus` lookup
are deleted, so the tool can no longer report another workflow's run. The sentence in `grants.ts` that handlers behave
"exactly as before" in this case is amended.

**Session closes midway.** `agent-runner.ts` passes `controller.signal` to the builder; the second read and the check before the
start use it. If the session has ended, nothing is started: on the grant path the existing aborted-and-spent text is returned
and `consumedAborted` is reported with `path: "handler"`; without a grant the text does not mention an approval. That text
moves to `grants.ts`, which `gate-flow.ts` already imports, so `github-tools.ts` does not import the gate. After the request
is sent, the read-back finishes inside its bounds and its result stays visible in the ops and the log line.

**Reports.** `wrapToolHandler` returns an error text and reports nothing, so the outcomes report themselves:

| Outcome | Op | Closed fields |
|---|---|---|
| `grant_missing`, `ref_moved`, `ref_unverified` | `approval-grant-refused` (warn, existing) | `reason`, `code`, `stage`, `status` |
| session limit, not sent, 3xx, 4xx except 408 | `approval-workflow-not-started` (warn, new) | `cause` (`session_limit`, `session_ended`, `not_sent`, `refused`), `status`, `path` (`grant`, `legacy`) |
| unknown outcome, unreadable answer, unreadable run | `approval-workflow-run-unconfirmed` (warn, new) | `cause`, `stage` (`start`, `read`), `status`, `tries`, `path` |
| another commit | `approval-workflow-commit-differs` (error, new) | `runId` |

Start-stage causes are reported on both paths. The "Workflow dispatched" line moves to WARN, because lower levels are not
shipped, and carries `runId`, `outcome` and `path` only (L5).

The tool description of `ref` says "short branch or tag name, for example main; not a path that starts with refs/, heads/ or tags/, and not a commit". The
tool description adds "If an earlier start has no recorded result, read the workflow's runs before asking again."

### 5. Card, inbox and requests made before the release

`render.ts`:

- Rows: REPOSITORY, WORKFLOW ID, ON REF, COMMIT (full, code style), INPUTS.
- Single-use line: "One-time · this workflow, branch or tag, and commit".
- Consequence text (CPO and CLO agreed wording):

  > Starts the workflow by branch or tag name, not by commit. The commit shown is the saved version of your code that name
  > pointed to when your agent asked. Soleur checks it again just before the start: if the name points to another commit, or
  > the check cannot be made, nothing starts and your agent has to ask you again. After the start, Soleur tries to read from
  > GitHub which commit the run used, and gives the result to your agent to report in the conversation where the request was
  > made. The workflow's steps are not shown here.

  One paragraph without line breaks: the card's info line collapses them.

- Inbox: "start workflow 4242 on main at commit abc1234 in org/repo".
- A stored request without a commit keeps the old single-use line, the old sentence and the old inbox text; its COMMIT row
  reads "Not recorded" in text style, not code style, so it does not look like a value.

`server/approval/superseded.ts` (new leaf): `isSupersededWorkflowAction(action)` is true for a stored
`github_trigger_workflow` action without a valid commit. After the last old server process has stopped, no gate can use such
a request.

- `view-model.ts` `readStoredApproval`: after the hash check, a `pending` one returns
  `{ kind: "unverifiable", cause: "superseded" }`. The landing page then shows its existing text ("This request cannot be
  shown right now. Nothing was approved. Ask your agent again.") and no Approve button. The CPO keeps that text: a second one
  for a one-day state is not worth it.
- An `approved` one keeps its landing page: Revoke must stay, and "Nothing was approved" would be untrue. A line says that the
  approval cannot be used (L7). It shows the old
  texts and "Not recorded".
- `reattach.ts`: sends no card for a pending or an approved one, and reports nothing. Without this, an approved old card would
  say "Ask your agent again" for an approval that cannot be used.
- `approvals/[id]/page.tsx`: one condition, so that `approval-landing-unverifiable` does not report a hash failure that did
  not happen.
- `inbox-enrich.ts`: no edit; a pending one falls back to its stored fixed title, any other shows the old inbox text.

A chat tab that was open during the release keeps the card it already shows; approving it there leads to a new request at the
next ask. This arm is needed for one day after the release (the 24 h life of a request). A `SOLEUR-DEBT` marker names its
removal.

### 6. What an Owner sees change

Only for "start this workflow" requests, today reachable in older conversations and in automatic sync and setup sessions:

- the COMMIT row, the two new texts and the inbox text above;
- on a busy branch, a late approval may have to be given again. Each new commit is a new request, and the old one stays until
  it expires. Requests of all tools share the limits of 5 waiting per conversation and 20 per workspace (migration 198), so
  unanswered ones can hold back others for up to 24 h. There is no second push notification while another request younger than
  10 minutes waits, and the "newer request" banner appears only while both cards are pending;
- no card when the name does not exist, is shared by a branch and a tag, or GitHub gives no answer within 10 s; the agent
  says why;
- up to 10 s more before a card appears;
- after a start, the agent says whether the run used the approved commit.

### 7. Residuals, as they will be recorded in ADR-309

- GitHub starts runs by name. Between our last read and GitHub accepting the start, the name can change. The run's own
  commit is read back and reported; a difference is reported as an error.
- The commit identifies the workflow file and the code at that commit. Actions, reusable workflows, images and
  downloads that the workflow names in another way are not bound by it.
- An approval is spent when the handler refuses. The request row then reads as used although nothing ran; the refusal
  report is the record.
- When the approval flow did not run in a turn, no commit is bound or checked.
- Requests of the earlier version. During the deploy an old process can still finish an old request by name, and an old page
  can draw a new request without its COMMIT row; a new handler still checks that request. After an app-only rollback,
  approvals are by name again and approvals that carry a commit go unused until they expire. A hash that does not match
  always denies.
- A renamed repository is refused until it is connected again under its new name.
- Hidden old pending requests cannot be declined and count toward the limits for up to 24 h.

### 8. Folded-in wording fix

`plugins/soleur/skills/postmerge/SKILL.md`, Phase 3, "Second server": "an app page in Phase 5 or 5.5" becomes "a production
page in Phase 5 or 5.5". The file is 47,964 bytes; the edit adds 6; the limit in
`plugins/soleur/test/skill-body-budget.json` is 48,000, which leaves 30. The brief asks for this wording only, so nothing else
in the file is trimmed; `soleur:ship` measures it again on the head it readies.

## Technical Considerations

- **Module graph.** `gate.ts` must not reach the decide path (`decide-boundary.test.ts` walks imports, dynamic ones
  included); `workflow-ref.ts` imports `github-api.ts` and `approval/canonical.ts` only.
- **Performance.** One extra GraphQL request (cost 1) at the gate, one in the handler, one run read. In the handler about
  88 s after the grant by the sum of the limits: 10 s read, 53 s for a token that is not cached, 15 s start, 10 s run read in
  total, not per try (T35; an estimate, not measured).
- **Test determinism.** Deadline tests use injected `deadlineMs` and fake timers, never wall-clock waits. Pattern: attach the
  result handlers first, advance with `vi.advanceTimersByTimeAsync` to one step before and then onto the deadline, assert a
  settled flag directly (a mutant must fail there, not by test timeout), assert `vi.getTimerCount()` is 0, and restore real
  timers in `afterEach`. Import the resolver statically and mock `githubApiPost`, so no backoff timer is counted.
- **NFR.** Availability of this one tool now depends on GitHub answering at ask time; it already depended on GitHub to
  start. Record under "NFR Impacts" of the ADR addendum.

### Attack Surface Enumeration

Paths through this tool. Other lanes to a workflow start are recorded in ADR-309 and are unchanged by this plan:

| Path | Checked by this change |
|---|---|
| Agent call, approval flow on (cards, live approval) | Yes: gate and handler |
| Agent call, approval flow on, re-ask of an approved request | Yes: same gate, same handler |
| Agent call, approval flow never on in the turn, or its flag could not be read (Owner-only card, #12597) | No commit check and no run read; one request, and the run id comes from GitHub's own answer. Allowed as today because the Owner answered that card directly in the same turn. Recorded residual |
| A request served by the earlier version during the deploy or after a rollback | No; see section 7 |
| Any other caller of `triggerWorkflow` | None exists (`git grep triggerWorkflow` over `server/`: `github-tools.ts` only). Scheduled jobs that start workflows are not approvals |

## User-Brand Impact

- **If this lands broken, the user experiences:** the approval card of "start this workflow" missing or naming a wrong
  commit, or an approved run that never starts although nothing changed.
- **If this leaks, the user's workflow is exposed via:** a run that uses a commit the Owner did not see, in the Owner's
  own repository with the workflow's own permissions. The stored commit id is repository metadata of the same class the
  push approvals store already.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** ADR-309 sets this tier for the whole approval flow, and one run on an unseen
  commit is enough to break the promise a card makes.

CPO sign-off: given at plan time on 2026-12-25 for the texts and states above. `soleur:engineering:review:user-impact-reviewer`
runs at review. Another CPO look is needed only if the consequence text changes meaning or old requests behave differently.

## Observability

```yaml
liveness_signal:
  what: "existing log markers SOLEUR_APPROVAL_* per gated call, plus the Workflow dispatched log line at WARN; no new recurring process is added"
  cadence: "per call"
  alert_target: "Sentry project web-platform, feature tag approval-queue"
  configured_in: "apps/web-platform/server/approval/ops.ts"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN, static messages, codes only"
  fail_loud: "op approval-workflow-commit-differs at error level; op approval-bind-failed at error level with a closed code"
failure_modes:
  - mode: "GitHub gives no usable answer at the gate"
    detection: "op approval-bind-failed, extra.code one of github_timeout, github_failed, no_installation; extra.stage one of http, graphql, rate_limit, shape, transport; extra.status for http"
    alert_route: "Sentry issue in web-platform"
  - mode: "the agent names a missing or shared ref"
    detection: "op approval-invalid-input, extra.stage bind, extra.code ref_not_found or ref_ambiguous"
    alert_route: "Sentry issue (warn)"
  - mode: "the ref moved, or could not be confirmed, between approval and start"
    detection: "op approval-grant-refused, extra.reason ref_moved or ref_unverified; extra.code moved, no_commit or the code of the failed read; extra.stage of that read, or unexpected with the fault's own code; extra.status"
    alert_route: "Sentry issue (warn)"
  - mode: "a run used another commit than the approved one"
    detection: "op approval-workflow-commit-differs, extra.runId and the workspace id, emitted by the handler process itself"
    alert_route: "Sentry issue (error); an email rule is a tracked follow-up"
  - mode: "a start or its commit could not be confirmed"
    detection: "op approval-workflow-run-unconfirmed, extra.cause one of no_answer, http, timeout, transport, bad_shape; extra.stage start or read; extra.status, extra.tries, extra.path; extra.errName, and extra.code when the fault has one"
    alert_route: "Sentry issue (warn)"
  - mode: "the session ended after an approval was used and before the start"
    detection: "op approval-consumed-aborted, extra.path handler"
    alert_route: "Sentry issue (warn)"
  - mode: "no start was made: session limit, session ended without an approval, request not sent, or GitHub refused"
    detection: "op approval-workflow-not-started, extra.cause one of session_limit, session_ended, not_sent, refused; extra.status, extra.path"
    alert_route: "Sentry issue (warn)"
logs:
  where: "container stdout, shipped to Better Stack"
  retention: "Better Stack plan retention; Sentry event retention for ops"
discoverability_test:
  command: "grep -c approval-workflow-commit-differs apps/web-platform/server/approval/ops.ts"
  expected_output: "1"
```

The gate and the handler run inside the web container; every probe above is emitted from there, and the closed `code`,
`reason` and `cause` values separate the competing causes in one event. Ref names, repository names and commits are not
put in events. A failed token mint produces two reports, the existing `generate-installation-token` one and the approval op;
both stay. Nobody is emailed for a differing commit until the follow-up rule exists.

## Encryption Posture

No new store, connection or cryptographic step: api.github.com over the existing pinned egress path, and the existing
`approval_request` row. The keyed hash construction is unchanged. The gate's schema block is therefore not required.

## GDPR / Compliance

Trigger (b) of plan Phase 2.7 fires (threshold). CLO ruling 2026-12-25: no edit to the Article 30 register, the three
public documents or their copies. PA-38 (c) lists `canonical_action` as "the exact fields of the proposed action, for
example…" and the push approvals already store a commit id under it. Readers, basis and 30-day text removal do not change.
One record changes: `knowledge-base/legal/compliance-posture.md`, approval-queue row, item (h), "Card-string note". Insert
directly after "state on the card what is read at execution":

> **[Superseded 2026-12-25 (#14595; fires on the merge of the pull request that carries it), as to "this workflow and
> ref":]** once that merge is deployed, the workflow card names "this workflow, branch or tag, and commit". The commit is the
> one the branch or tag pointed to when the approval was asked for; it is in the keyed fingerprint and shown on the card. A
> request created by the earlier version (before or during the deploy, or after a rollback to it) names the workflow and ref
> only and shows no commit; see ADR-309. GitHub
> starts runs by name, so the commit is checked just before the start and read back after it. The card does not say
> "exact". This closes no limb of this gate and permits no non-canary ON. A v1 CLO-agent position, human review owed.

CLO conditions, each with a test: a failed check starts nothing; the agent is told all three outcomes; the new text shows
only with a commit; no message to the agent repeats the stored action.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-309 (no new ADR; it extends an existing decision):

- Table under "Bound versus executed", `github_trigger_workflow` row: disposition "**Bind and re-check** the commit…",
  residual as in section 7 above. The paragraph after the table and the quoted card sentence change to match.
- Counts that become false. "Bound versus executed": "the three handlers that need it", "the three grant-checked tools",
  "the other five approval-required tools", "a REQUIRED argument of the three builders". "Rollback and post-deploy
  verification": the same two counts, and "An app-only rollback … is safe" gets the effect from section 7. "Consequences":
  "Three tools keep stated residuals (… workflow file at the ref)". Dated text gets a dated forward pointer instead.
- New dated addendum "2026-12-25 (Closes #14595…)": the resolver, both-names rule, deadline, the two shapes under version
  1, the two new refusal reasons, the single send, the read-back, the one start shape on both paths, the
  shared request limits, the residuals, the battery count, and the rejected alternatives: a hash version bump, a new field
  name, REST reads, cancelling the run, re-reading before consume, falling back to a name-only approval. "Ruled by the CTO agent" with the path of `decision-challenges.md`.
- Item (g) of the 2026-12-23 addendum gets a dated forward pointer; dated text is not rewritten.

### C4 views

No C4 impact. All three files (`model.c4`, `views.c4`, `spec.c4`) were read. Checked: external actors (the Owner, already
`founder`; no new one); external systems (`github`, already modelled); stores (`approvalStore`, whose description names no
per-tool field and stays true: "eight gated agent tools", "One row per exact action", "releases the agent's next identical
call once"); relationships (`engine -> github` "Git operations and CI" covers a ref read, a start and a run read;
`webapp -> approvalStore` and `engine -> approvalStore` are unchanged). No access relationship changes. The conclusion is
backed by `plugins/soleur/test/c4-count-parity.test.sh`, which stays green.

### Sequencing

The amendment is true on merge. Nothing waits for a soak.

## Guard Contract

### Guard 1 — a workflow start happens only for the commit the Owner approved, as last read

**Property.** Once the approval flow has run in the turn (`grants.enforcing`), `github_trigger_workflow` sends no start
request unless the commit in the Owner-approved canonical
action equals the commit the approved name resolved to in the last read before that request.

**Assembly.** Three chokepoints, each a single place that all calls go through. (1) `resolveServerDerived` in `gate.ts`, the
only producer of server-derived fields, feeding `SPECS[tool].server` in `canonical.ts`, which refuses an action without the
field. (2) `putGrant` in `gate-flow.ts`, the only writer of grants, on both allow paths. (3) the workflow handler, the only
caller of the start request; its branch without a grant is row 3 of the attack-surface table. `resolveWorkflowRefCommit` is the one function that turns a name
into a commit for (1) and (3). `builder-grants-required.test.ts` finds grant-reading builders by import, so a new builder
cannot skip the grant argument.

**Mutation matrix.**

| # | Mutation | Must go red in |
|---|---|---|
| WR1 | the workflow case of the gate returns the repository only | gate-deps |
| WR2 | the workflow spec drops `headSha` | canonical |
| WR3 | inside `gate.ts`, a resolver failure falls back to a repository-only binding | gate-deps |
| WR4 | branch and tag both present: the branch wins | workflow-ref |
| WR5 | the `prefix + name` check is removed | workflow-ref |
| WR6 | an annotated tag yields the tag object's id | workflow-ref |
| WR7 | a GraphQL answer with `errors` and a valid repository is used | workflow-ref |
| WR8 | a null repository without `errors` reads as "not found" | workflow-ref |
| WR9 | the refusal of `refs/`, `heads/`, `tags/` and 40-hex names is removed | workflow-ref (such a ref exists in the fixture) |
| WR10 | the race with the deadline is removed | workflow-ref (transport that ignores the signal; settled flag) |
| WR11 | the handler ignores a `refuse` from `checkGrant` | workflow-grant (the mutant must reach the start request) |
| WR12 | the comparison with the approved commit is always true | workflow-grant |
| WR13 | a failed second read starts the run | workflow-grant |
| WR14 | REORDER: the start request is sent before the second read has finished | workflow-grant (the read is held on a deferred promise: no start before its release, one after) |
| WR15 | the session check before the start is removed | workflow-grant |
| WR16 | the note always says "same" | trigger-workflow |
| WR17 | the transport ignores `retry: false` | github-api-retry |
| WR18 | `triggerWorkflow` no longer passes `retry: false` | trigger-workflow |
| WR19 | the old-request check in `view-model.ts` is removed | landing-page |
| WR20 | `reattach.ts` ignores the old-request predicate | reattach-redaction (one pending and one approved row, Owner viewer) |
| WR21 | the card drops the COMMIT row | render |
| WR22 | the default resolver gets a wrong installation | gate-deps (module mocked; the injected seam skips this wiring) |
| WR23 | the default resolver gets a wrong repository | gate-deps (as above) |
| WR24 | the default resolver gets a wrong ref | gate-deps (as above) |
| WR25 | the default resolver gets no signal | gate-deps (as above) |
| WR26 | a GitHub failure gets the not-found text | gate-flow |

Case titles of parameterised tests carry the code or status, because the battery attributes a kill by exact title count. The
session-slot reservation and the checks on the run answer have plain tests and no row.

Second member: two plain tests in workflow-grant, without a row because the design has no cache to mutate. Grant, call,
grant, call with the name moving in between: the second call reads again and refuses. Two grants before two calls: one start
and one refusal, because a second grant for the same arguments replaces the first.

**Harness rows.** The battery already mutates itself (19 harness checks, exact kill attribution, a named detector per row,
an exact census, and a floor on its own dispatch). Must-pass inputs that are not the usual branch: a lightweight tag, an
annotated tag, a branch name with slashes, a start whose run read fails (started, reported as not confirmed), and a stored
request without a commit that is already finished (still shown).

**Anchor.** The census numbers live in the battery and, independently, in the CI matrix, the main-health monitor, three
plugin tests and `scripts/test-all-webplat-gate.test.sh`, so one edit cannot shrink the table unseen. The pinned hashes in `hash-key.test.ts` and
`canonical-schema-drift.test.ts` move only for `github_trigger_workflow`; the other pinned values staying the same is the
evidence that no other tool's hash changed.

**Constraint-first fork.** The rule is enforced by a schema that refuses an action without a commit and by one resolver
function, not by scanning source text. The mutation rows are the only text-anchored part.

## Implementation Phases

TDD in every phase: the failing test first, then the code.

### Phase 0: Preconditions

1. `git fetch origin main`; check that `server/approval/`, `github-tools.ts`, `github-api.ts`, `trigger-workflow.ts` and the
   battery did not move; merge main if they did.
2. Re-read each file before editing it.

### Phase 1: Transport and resolver

1. `github-api.ts`: `opts.signal`, `opts.retry`. Tests: a 5xx with `retry: false` sends once; the default still sends three
   times; an aborted signal stops the mint and the request; a scrubbed 403 gives no path and no message; a 3xx
   is returned as it is; one test per phase (`not_sent`, `sent`, `accepted`).
2. `WorkflowRefError` in `canonical.ts`, `workflow-ref.ts` and `test/workflow-ref.test.ts`: every code and stage, both
   must-pass tag shapes, both-present, exact-name check, null repository, `errors`, slow mint, slow query, slow body, a
   transport that ignores the signal, caller abort, a mint failure, and the resolver's own timer cleared.
3. Read the published schema of `return_run_details` once more before Phase 3 depends on it. Do not start a workflow to test
   it; the unconfirmed op is the production signal.

### Phase 2: Canonical action and gate

1. `canonical.ts`; fixtures; the pinned hash of this tool in `hash-key.test.ts` and `canonical-schema-drift.test.ts`.
2. `gate-types.ts`, `gate.ts`, both runners. Every `createApprovalGateDeps` call in tests gets `installationId`
   (`cc-push-boundaries`, `gate-notify`, `gate-deps`; the two cc-dispatcher suites pass the runner's own arguments through).
3. `gate-flow.ts`: the `Record` of texts, the signal, the three reworded texts.

### Phase 3: Handler and start

1. `ops.ts`: two reasons, three ops, and the comments of `bindFailed` and `invalidInput`, which name only a reply target.
   `grants.ts`: texts, refusal entries, comments ("four grant-checked tools").
2. `trigger-workflow.ts` and `github-tools.ts` per section 4. New `test/github-tools-workflow-grant.test.ts`. It mocks
   `workflow-ref` explicitly and keeps the real `trigger-workflow` over a mocked `github-api`. The mocks of
   `github-tools-push-grant.test.ts` must not be copied: `github-app` as `{}` makes the second read fail for the wrong reason.
   Exact text for every row of the tables in section 4, a hung run read, two calls on the last session slot, and a session
   that ends during the second read and after the start.

### Phase 4: Card and old requests

1. `render.ts`, `superseded.ts`, `view-model.ts`, `reattach.ts`, the one condition in `page.tsx`.
2. Tests: render (new and old shape), landing page (no Approve button, no op), reattach (no frame, no report), inbox.

### Phase 5: Mutation battery

1. Re-anchor `G1-C11` (its anchor now occurs twice: include the push spec's own line), `G1-GD11` (split: PR and workflow no
   longer share a return; update its `kill` title) and `G1-8e` (its anchor is the two-argument `resolveServerDerived` call). `G1-GD14`, `G1-X7` and
   `G1-PG1` keep unique anchors only if the new code does not copy the push spelling; check each and widen the anchor if it
   does.
2. Add WR1 to WR26 as `G1-WR1`…`G1-WR26`. Six suites are new to the battery and each needs a `T_*` constant and a `FLOOR`
   entry: `workflow-ref`, `github-tools-workflow-grant`, `trigger-workflow`, `github-api-retry`, `landing-page.test.tsx`,
   `reattach-redaction`. Recompute the numbers from the battery itself; expected, all of them with one more change if the
   number of rows or control files changes:

   | Literal | Now | After |
   |---|---|---|
   | `DECLARED_TOTAL`, `MIN_MUTANTS` | 440 | 466 |
   | must-kill census, `MIN_KILLED` | 434 | 460 |
   | `MIN_UNCONDITIONAL_CHECKS` | 500 | 532 |
   | `MIN_CHECKS` | 942 | 1000 |
   | last arm | `286-440` | `286-466` |
   | out-of-bounds probe | `1-441` | `1-467` |

   Follow step 6 of "Adding a row" in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` for every
   mirror, `EXPECTED_LEGS` in the main-health monitor included. Easily missed literals: `--rows 1-441` and
   `MIN_UNCONDITIONAL_CHECKS=500` in `ci-webplat-mutations-skip.test.sh`, and `DECLARED_TOTAL=441` in
   `scripts-shard-totality-mutations.sh`. CI does not check `MIN_KILLED` or `MIN_CHECKS`.
3. Locally run only `--check-anchors` and `--only 'G1-WR|G1-C11|G1-GD11|G1-GD14|G1-8e|G1-X7|G1-PG1'`; CI runs the arms.
   Run `python3 plugins/soleur/test/ci-webplat-mutations-kb-census.py` once the two new suites exist and act on what it names.

### Phase 6: Records and the folded-in fix

1. ADR-309, `compliance-posture.md`, the runbook's one-line count history, `postmerge/SKILL.md`.
2. Design source: `soleur:product:design:ux-design-lead` edits
   `knowledge-base/product/design/approvals/approval-request.pen` and exports the screenshots: one new frame, the 390 px
   landing card of a workflow start with the full 40-character commit and the whole composed paragraph (about 112 words);
   and the "GitHub · Trigger workflow" block of frame 03, which shows rows the card does not have.

### Phase 7: Follow-ups and PR

1. File two issues with neutral text: (a) a Sentry email rule for `approval-workflow-commit-differs`; (b) show the workflow's
   name next to its id on the card. Each has a reason, a re-evaluation condition and a milestone. The alert rule is not in
   this PR because it is applied to production on merge.
2. PR body: first line answers "does merging this change production?" (yes: it changes what a workflow approval covers for
   workspaces with the flag on; no infrastructure apply). `Closes #14595`, `Ref #9601`, `Ref #11534`, `## Changelog`,
   label `semver:minor`, the rulings, and the hold.
3. Stop at the hold. Do not merge, do not arm auto-merge.

## Files to Create

- `apps/web-platform/server/workflow-ref.ts`
- `apps/web-platform/server/approval/superseded.ts`
- `apps/web-platform/test/workflow-ref.test.ts`
- `apps/web-platform/test/github-tools-workflow-grant.test.ts`

## Files to Edit

Server:

- `apps/web-platform/server/approval/canonical.ts`
- `apps/web-platform/server/approval/gate.ts`
- `apps/web-platform/server/approval/gate-types.ts`
- `apps/web-platform/server/approval/gate-flow.ts`
- `apps/web-platform/server/approval/grants.ts`
- `apps/web-platform/server/approval/ops.ts`
- `apps/web-platform/server/approval/render.ts`
- `apps/web-platform/server/approval/view-model.ts`
- `apps/web-platform/server/approval/reattach.ts`
- `apps/web-platform/server/github-tools.ts`
- `apps/web-platform/server/github-api.ts`
- `apps/web-platform/server/trigger-workflow.ts`
- `apps/web-platform/server/agent-runner.ts`
- `apps/web-platform/server/cc-dispatcher.ts`
- `apps/web-platform/app/(dashboard)/dashboard/approvals/[id]/page.tsx` (one report condition, no visual change)

Tests:

- `apps/web-platform/test/approval/fixtures.ts`
- `apps/web-platform/test/approval/canonical.test.ts`
- `apps/web-platform/test/approval/canonical-schema-drift.test.ts`
- `apps/web-platform/test/approval/hash-key.test.ts`
- `apps/web-platform/test/approval/gate-deps.test.ts`
- `apps/web-platform/test/approval/gate-flow.test.ts`
- `apps/web-platform/test/approval/gate-notify.test.ts`
- `apps/web-platform/test/approval/runner-census.test.ts` (pins `installationId` and `effectiveInstallationId` at the two calls)
- `apps/web-platform/test/approval/cc-push-boundaries.test.ts`
- `apps/web-platform/test/approval/approval-ops-real-sink.test.ts`
- `apps/web-platform/test/approval/grants.test.ts`
- `apps/web-platform/test/permission-callback-platform-gate-expiry.test.ts`
- `apps/web-platform/test/approval/render.test.ts`
- `apps/web-platform/test/approval/landing-page.test.tsx`
- `apps/web-platform/test/approval/reattach-redaction.test.ts`
- `apps/web-platform/test/approval/inbox-surfaces.test.tsx`
- `apps/web-platform/test/trigger-workflow.test.ts`
- `apps/web-platform/test/github-api-retry.test.ts`
- `apps/web-platform/test/approval-guard1-mutation.test.sh`

CI mirrors of the battery's row count:

- `.github/workflows/ci.yml`
- `.github/workflows/main-health-monitor.yml`
- `plugins/soleur/test/ci-webplat-mutations-skip.test.sh`
- `plugins/soleur/test/main-health-monitor-workflow.test.sh`
- `plugins/soleur/test/scripts-shard-totality-mutations.sh`
- `scripts/test-all-webplat-gate.test.sh`

Records:

- `knowledge-base/engineering/architecture/decisions/ADR-309-durable-action-bound-approval-requests.md`
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- `knowledge-base/legal/compliance-posture.md`
- `knowledge-base/product/design/approvals/approval-request.pen` (and its screenshots)
- `plugins/soleur/skills/postmerge/SKILL.md`

Checked and unchanged: `notify.ts`, `inbox-enrich.ts`, `hash-key.ts`, `service.ts`, `waiters.ts`, `lib/approval-wire.ts`,
`lib/approval-copy.ts`, `components/chat/approval-request-card.tsx`, all migrations, the three public legal documents and
their copies, `infra/`.

## Open Code-Review Overlap

4 open code-review issues name files this plan edits: #3242 (`agent-runner.ts`, `cc-dispatcher.ts`), #3243
(`cc-dispatcher.ts`), and #8881 and #2965 (`ci.yml`). Disposition for all: **acknowledge**. This plan adds one argument to
one call in each runner and changes one number in the workflow; none of those issues is about approvals, and folding them
in would widen a change that needs a narrow review.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "resolve the ref to a commit sha at the gate" [brief] | Solution 1 and 3; Phases 1 and 2 | mapped |
| 2 | "add it to the canonical action as a server-derived field" [brief] | Solution 3; Phase 2 | mapped |
| 3 | "show it on the card" [brief] | Solution 5; Phase 4 | mapped |
| 4 | "have the handler refuse when the ref no longer resolves to that sha" [brief] | Solution 4; Phase 3 | mapped |
| 5 | "FOLD IN one wording fix: plugins/soleur/skills/postmerge/SKILL.md" [brief] | Solution 8; Phase 6 | mapped |
| 6 | "HARD STOP BEFORE MERGE" [brief] | Operator Holds; Phase 7 | mapped |
| 7 | "whether run's head_sha can be read back and reported to the Owner" [brief] | Research Insights; Solution 4 step 6 | mapped |
| 8 | "fail closed, bounded wait" [brief] | Solution 1 and 3 | mapped |
| 9 | "ADR-309 amendment" [brief] | Architecture Decision; Phase 6 | mapped |
| 10 | "say what an Owner sees change" [brief] | Solution 6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Resolver, canonical field, gate wiring | "resolve the ref to a commit sha at the gate, add it to the canonical action as a server-derived field" | asked |
| COMMIT row and texts | "show it on the card" | asked |
| Handler re-check | "have the handler refuse when the ref no longer resolves to that sha" | asked |
| Read-back of the run's commit | "whether run's head_sha can be read back and reported to the Owner" | asked |
| Single send of the start request | — | inferred — justification: one approval must not lead to two start requests, and a re-send after a long backoff would widen the interval the re-check is meant to shorten (CTO T8) |
| Old-request arm (superseded) | "canonical version/hash compatibility for approvals pending across deploy" | asked |
| Mutation rows and CI mirrors | — | inferred — justification: ADR-309's battery must cover each new refusal, and its row count is pinned in six files that go red otherwise |
| One start shape on both paths | — | inferred — justification: it deletes the run lookup that can name another workflow's run, which would contradict the read-back (CTO T19) |
| Compliance-posture note | "whether legal docs/CLO record describe coverage" | asked |
| One frame in the design source | — | inferred — justification: CPO sign-off condition 5 |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `plugins/soleur`, `.github` and `scripts`, `knowledge-base`
- Planned files: 49 | Estimated changed lines: about 1,300, two thirds of them tests and records
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR. The brief says "One PR". The product change is 17 server files; the rest are pinned mirrors,
  tests and records that go red or untrue if they ship apart. The gate and the handler cannot be split: a gate that binds
  a commit no handler checks would make the card promise something that is not done.

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Dispatch the commit instead of the name | GitHub documents branch or tag names only |
| Three REST reads | Different instants, and an error-level log line on every normal call |
| Raise the canonical version | Breaks live requests of all eight tools |
| Accept a shared name when both point to one commit | Either can move, and the choice GitHub makes is not documented |
| Fall back to a name-only approval when GitHub does not answer | The card would promise less without saying so |
| Re-read before consuming the approval | The handler check is needed anyway, and a live approval for an old commit would remain |
| Cancel a run whose commit differs | A second write nobody approved, and a half-finished run can be worse |

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. An approval request for this tool stores a 40-character commit in `canonical_action.fields.headSha`, and a
      request without one cannot be built (`canonical.test.ts`, `gate-deps.test.ts`).
- [x] AC2. The resolver returns the commit for a branch, a branch with slashes, a lightweight tag and an annotated tag; it
      refuses a missing name, a shared name, a raw sha and a `refs/` path (`workflow-ref.test.ts`).
- [x] AC3. With GitHub silent, the gate denies within the deadline, creates no request, holds no session slot and shows no
      card; the agent text says the user can ask again (`gate-flow.test.ts` with a resolver that calls the real
      `resolveWorkflowRefCommit`, a small `deadlineMs` and a `githubApiPost` that never settles).
- [x] AC4. The handler sends no start request when the grant is missing, the grant has no commit, the name points to
      another commit, the name is gone or shared, or the second read fails (`github-tools-workflow-grant.test.ts`).
- [x] AC5. On the grant path the start request is sent only after the second read has finished, and not at all when the
      session ended meanwhile (`github-tools-workflow-grant.test.ts`, deferred promise).
- [x] AC6. The start request is sent exactly once for a 5xx, a timeout and a network error, and the text says the workflow
      may or may not have started. A failure before sending, and a 4xx other than 408, say that nothing was started and use no
      session slot. Each of these reports once.
- [x] AC7. After a start on the grant path the tool result reports same, different or not confirmed, from the run GitHub
      named. `trigger-workflow.ts` no longer reads a list of runs on any path. A difference emits one `approval-workflow-commit-differs` at error level.
- [x] AC8. The card shows the full commit and the agreed texts; the inbox line shows the short commit. A finished request
      from before the release shows "Not recorded" (`render.test.ts`).
- [x] AC9. A pending request from before the release shows no Approve button on a freshly loaded landing page and raises no
      `approval-landing-unverifiable`. A pending or approved one sends no card on reconnect. An approved one keeps Revoke on
      its landing page (`landing-page.test.tsx`, `reattach-redaction.test.ts`).
- [x] AC10. In the pinned maps of `hash-key.test.ts` and `canonical-schema-drift.test.ts` only the value of
      `github_trigger_workflow` changes; the other seven stay as they are in each.
- [ ] AC11. The battery has every row of the matrix, its literals equal the table in Phase 5, `--check-anchors` is clean, and
      the three CI arms are green on the pushed head.
- [x] AC13. ADR-309, `compliance-posture.md` and the design source match the shipped texts; the single-use string is
      identical in `render.ts` and the posture row.
- [x] AC14. `postmerge/SKILL.md` contains "a production page in Phase 5 or 5.5" once, no longer contains "an app page in
      Phase 5 or 5.5", and is at most 48,000 bytes.
- [x] AC15. `git diff --name-only origin/main...HEAD` lists no file under `apps/web-platform/supabase/migrations/` or
      `apps/web-platform/infra/`.

### Process gates

- [x] AC12. No text in the diff says a run is certain to use the approved commit, makes a public security claim, or
      describes how a check could be avoided (read by the review seats).
- [x] AC16. The two follow-up issues exist and are linked in the PR body.
- [ ] AC17. PR #14681 is not merged and auto-merge is not armed until the operator's typed go is in the session.

### Post-merge (automated)

- [ ] AC18. `soleur:postmerge` confirms the release on both servers and that both run the new version, and
      reads Sentry since the deploy for `approval-bind-failed`, `approval-grant-refused`, `approval-workflow-not-started`,
      `approval-workflow-run-unconfirmed`, `approval-workflow-commit-differs` and `approval-cap-reached`. No production workflow is started to test this.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Rulings T1 to T30, 2026-12-25 (T15 to T25 after plan review, T26 to T30 after the deepen pass). The first batch amended the draft in six places: split texts by cause, a reason for a grant
without a commit, the path when the flow did not run, a single send with an "unknown" outcome, a second op, and
the page condition. Disqualified: any claim of certainty, any claim about actions named by the workflow, `runs[0]` as the
approved run, a name-only fallback.

### Legal (CLO)

**Status:** reviewed
**Assessment:** L1 to L4, 2026-12-25. No public document or register edit; one posture-row note; card text corrected to say
the start is by name and the commit is read back. v1 CLO-agent position, human review owed.

### Product/UX Gate

**Tier:** blocking (mechanical: `approvals/[id]/page.tsx` is in the edit list, for one report condition with no visual change)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer, soleur:product:design:ux-design-lead (advisory)
**Skipped specialists:** none
**Pencil available:** yes

Wireframes: the approved design source is committed at `knowledge-base/product/design/approvals/approval-request.pen`
(frame 02, push card with a COMMIT row; frame 04, card states; frame 07, landing page). No new screen, component or layout
is made. The plan phase may write only plan and spec files, so the workflow-card frame (and the fix to frame 03) is added by
`soleur:product:design:ux-design-lead` in Phase 6.

#### Findings

CPO signed off with five conditions; all are in the plan (texts, three separate gate texts, the moved text, no Approve
button on old pending requests, records). Follow-up kept: show the workflow's name on the card. The CPO also asks to move
#14595 to the Phase 4 milestone, which is a priority choice and is recorded for the operator.

## Test Scenarios

| Given | When | Then |
|---|---|---|
| `main` points to A, approval for A is live | the agent asks again, `main` still at A | consumed, second read A, one start, "same" |
| as above | `main` moved to B before the re-ask | new hash, a new request for B, nothing started |
| as above | `main` moves to B between consume and the second read | `ref_moved`, nothing started |
| as above | the run GitHub started used B | "different", one error op |
| the Owner approved A | GitHub does not answer the second read | `ref_unverified`, nothing started, within the deadline |
| a tag and a branch are both `v1` | the agent asks | no request, the shared-name text |
| an annotated tag `v2` | the agent asks | the card shows the commit, not the tag object |
| the start request gets a 502 | - | one request only, "may or may not have started" |
| the run is not readable yet | the read is retried on 404 inside its bound | "not confirmed" at the latest after 10 s |
| an approval was given late, `main` moved | the agent asks again and nobody answers in time | the pending text says a changed commit needs a new request |
| the token mint fails before the start | - | "could not be sent, so nothing was started", no slot used |
| GitHub accepts the start, its answer cannot be read | - | started, commit not confirmed |
| two grants for the same arguments, one after the other | the name moves between them | the second call reads again and refuses |
| the session is stopped during the second read | - | nothing started, the aborted-and-spent text |
| one session slot is left | two calls run at once | one start, one limit refusal |
| the repository was renamed | the agent asks | no request, the "no usable answer" text |
| a request from before the release is pending | the Owner opens the link | the fixed text, no Approve button |
| a request from before the release is approved | the agent asks again | a new request with a commit; no old card on reconnect |
| the session ends while GitHub is slow | - | the session-ended text, no bind failure report |

## Risks & Mitigations

- **Busy branches ask more often** and can fill the shared request limits. Accepted by the CPO and the CTO; the text explains
  it before approval. If `approval-cap-reached` appears for this tool, replacing an older request gets its own migration.
- **When GitHub does not answer, this tool cannot be used.** It already could not start a run without GitHub. The text invites a later retry.
- **Two shapes under one version.** Recorded in ADR-309; the old-request arm is marked for removal.
- **The read-back depends on `return_run_details`.** If GitHub returns no details, the result is "not confirmed" and the
  warn op makes it visible. The start itself is not affected.
- **Deploy overlap and rollback.** Recorded in section 7. AC18 checks that both servers run the new version.
- **Relaxed retries.** The three-times send also covered short GitHub errors. That role is dropped for the start only; the
  user decides after an unknown outcome.
- **Precedents.** Signal plus race: `resolve-protected-branches.ts`. GraphQL through `githubApiPost`: `github-read-tools.ts`.
  Grant check in a handler: the push handler. No precedent for the phase on a thrown error; reviewers should look there.
- **CI time.** 26 more rows in the last arm add about one to two minutes under a 20-minute step limit.

## Dependencies

None. No order with other open PRs. #14596 is separate and stays open.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or lacks the threshold fails `deepen-plan` Phase 4.6.
- `G1-C11`'s anchor must occur exactly once; after this change the short form occurs twice. `G1-8e` loses its anchor.
- `runner-census.test.ts` matches the wiring text of `createApprovalGateDeps({`; keep that spelling in both runners.
- `gate-flow.ts` has `G1-R8` anchored on the bind-failed block; keep the block's text or re-anchor in the same commit.
- `render-sink-scan.test.ts` allow-lists importers of `view-model.ts`: `reattach.ts` must import `superseded.ts` instead.

## References

- Issue #14595; epic #9601; #11534; PR #14584; PR #14681
- ADR-309, "Bound versus executed: ExecutionGrants" and the 2026-12-23 addendum
- `apps/web-platform/server/approval/workspace-head.ts` (pattern for a leaf reader with closed reasons)
- `apps/web-platform/server/resolve-protected-branches.ts` (pattern for signal plus race, lazy import)
- `apps/web-platform/server/github-read-tools.ts` (pattern for GraphQL through `githubApiPost`)
