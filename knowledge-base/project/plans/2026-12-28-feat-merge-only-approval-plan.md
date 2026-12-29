---
title: "feat(approvals): ask the owner to approve the merge, not each push or pull request by the agent"
date: 2026-12-28
slug: feat-merge-only-approval
branch: feat-merge-only-approval
issue: 14893
type: feat
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
blocked_by: [12668, 11637, 13618]
---

# feat(approvals): merge-only approval

## Overview

An agent in a web conversation pushes to a branch that Soleur names and opens its pull request without a card for each step. The
workspace Owner approves the merge on a card tied to the exact pull request and commit. Public repositories, and private ones whose
CI can use secrets, get one publishing card per conversation and pull request. The feature ships switched off.

The work is one measuring task and eight pull requests. The merge card and every stop control land before any code that pushes
without a card. Building waits for #12668, then for the credential broker to be on in a Jikigai workspace and cards per task to be
counted; the count is recorded and sets no pass mark. Only the measuring task (Phase 0) can start earlier. Every pull request uses `Ref #14893`. The issue closes after the Jikigai trial is decided, not when the last pull request merges.

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
|---|---|---|
| TR3, TR9: one atomic step re-checks, counts and writes the audit row | The row cannot know the outcome before the push, and the scan needs the private copy made inside `pushApproved` | Two steps: authorize before the token, settle after the push |
| TR2: fast-forward from the last commit | The push has no lease, and a lease alone accepted a non-fast-forward (measured by the CTO) | Lease on GitHub's live tip plus an ancestry check in the private copy |
| TR2: one branch per conversation, insert-once | A second task or an undo in the same conversation would have no branch | One active server-named branch per pull request |
| TR4: scan all new commits | Workspaces are cloned with `--depth 1`; the copy ends at a boundary the agent can edit; nothing records what GitHub already has | Exclude only commits GitHub confirms; refuse a commit whose parent is neither new nor excluded |
| TR4: a server-side scan | No scanner in the image. Run directly on repository files, gitleaks skips some files and reads the repository's own config | A pinned binary on files the server prepares, with a canary in each |
| TR4, TR5: these checks can ask for a card | They run in the push handler, after the gate has decided; a handler cannot return to the gate | A stored note per commit makes the repeated call raise the card |
| TR5: workflow changes need a card | The live `soleur-ai` App has no `workflows` permission, so GitHub probably refuses them even with a card | Measure in Phase 0; never offer a card that cannot work |
| TR8: use scoped tokens | `mintScopedInstallationToken` refuses private repositories that have forks or allow forking | Use `generateInstallationToken` with `permissions` and `repositories` |
| FR3: the agent opens a pull request | `create_pull_request` is not registered in web conversations and never checks a grant | Phase 3 registers it with a grant check and a card first |
| FR4: check results for the commit | The App cannot read commit statuses | Gate on GitHub's merge state; measure in Phase 0 whether that state sees them |
| Acceptance: existing tests pass unchanged | The execution grant gains a required `origin` | "Existing behaviour is unchanged"; fixtures may gain the field |

## Research Insights

Paths are under `apps/web-platform/` unless they start with another root. Facts were read from this branch at `3c687a1945` on
2026-12-28.

**Premise validation.** #14893 and its blocker #12668 are open; #12668 has no closing pull request. `approval-queue` is on for
every production workspace and `credential-broker` is off everywhere (live flag read, 2026-12-28). Draft pull request #14898 (for
#14892) edits `server/credential-broker/classify.ts`, `server/credential-broker/vend-agent-text.ts`, `server/cc-dispatcher.ts` and
ADR-325, so broker work here comes after it. #14839 and #14860 also edit `server/cc-dispatcher.ts`; #14883 also edits ADR-325. No open
pull request names #14893, #12668, #13618 or #14896. The newest migration on main is 213 and the newest ADR is 359; open pull requests
use 355, 356 and 358, so both new numbers are provisional.

**Property List.**

- P1: in an eligible session, a push to the conversation's own branch needs no card.
- P2: no path merges into the default branch without an Owner's approval of that pull request and commit.
- P3: no known secret format leaves in an uncarded push.
- P4: an uncarded push cannot reach CI secrets without an Owner having been told.
- P5: the Owner sees each uncarded push and can stop the next one.
- P6: every uncarded push can be accounted for later without storing its content.
- P7: with the feature off, behaviour is what it is today.

**Cut List.**

- Broker allow path without a card: buys P1; the platform push tool already pushes a pinned commit from a private copy.
- Reusable approval row: buys P1; breaks ADR-309 invariant 2.
- New scheduled job for overdue grants and old audit rows: buys P6; `server/inngest/functions/cron-approval-expiry.ts` already runs on
  a schedule with a monitor. Expiry itself is checked at each use, never by the job.
- New notification kinds: buys P5; `ApprovalNotifyKind` `requested` already carries content-free text for any card.
- Community tools for scanning, approval or branch naming: none fits a hosted product (three registries searched).

**The push path today.**

- `server/permission-callback.ts` sends a gated platform tool to `runApprovalGate` in `server/approval/gate-flow.ts`, whose
  `allowWithGrant` is the only caller of `putGrant` (`server/approval/grants.ts`). The handler in `server/github-tools.ts`
  (`buildGithubPushBranchTool`) accepts any grant that carries `headSha`, then pushes to the branch the agent named.
- `pushApproved` in `server/push-branch.ts` runs: check target, wait for a place, make the private copy, check the repository, mint,
  push. The private copy holds the commit's history down to the clone's shallow boundary, with no refs and no remote. Nothing reads the remote branch tip.
- The token for that push, and the one in `createPullRequest` (`server/github-app.ts`), are not limited to a repository or to
  permissions. `generateInstallationToken` accepts both limits; `mintScopedInstallationToken` also reads them back, and only
  `server/egress-chain.ts` uses it.
- `create_pull_request` is not registered in web conversations. Only `github_push_branch` is (`server/cc-github-push.ts`).
- The broker posture is computed in `server/cc-dispatcher.ts` (`resolveBrokerPosture`, `server/credential-broker/b1-seam.ts`) in the
  same closure as the push tool's registration, but is not passed to it.

**What does not exist on the server.** A merge tool (one cron merges, `server/inngest/functions/_cron-safe-commit.ts`), a read of
commit statuses, a read of rulesets or a merge queue, a workflow list, a secret scanner in the image, a server-named branch, and a
grant record. The customer App manifest and the live `soleur-ai` App (read 2026-12-28) have no `statuses` and no `workflows`
permission.

**Registrations a new gated tool or table must join.** ADR-309 § "Adding a gated tool" is the checklist for tools; the
`approval_request.tool_name` CHECK needs a migration shaped like 189. A table with a user id joins: `server/dsar-export-allowlist.ts`
(two lists), `server/dsar-export.ts`, `server/account-delete.ts`, `test/rls-fuzz/{table-grants,targets,rpc-cases}.ts`,
`test/helpers/tenant-isolation-teardown.ts`, `infra/mu1-cleanup-guard.mjs`, `supabase/verify/174_api_data_grants_snapshot.sql`, and
`scripts/preflight-worm-cascade-contradiction.sh` must stay green. A flag joins `lib/feature-flags/server.ts`, `.env.example` and
`plugins/soleur/skills/flag-set-role/scripts/flip.sh`.

**Nearest patterns.** Owner-only setting with a confirmation: migration 158, `app/api/workspace/web-egress/route.ts`,
`components/settings/web-egress-toggle.tsx`; its audit is a log line, so it does not meet TR9. A server-written line that survives a
reload: `server/messages/insert-turn-summary.ts` with a widened `messages_message_kind_chk` (migration 105); agent history already
skips such rows. Atomic, re-checked use: `consume_approval` (migration 180). Pinned binary in the image: `iron-proxy` in `Dockerfile`.

**GitHub and gitleaks (documentation).**

- [Merge call](https://docs.github.com/en/rest/pulls/pulls#merge-a-pull-request): `sha` must match the head or the answer is 409. It
  takes no base, does not support a merge queue, and answers 405 for "cannot be performed" without saying why.
- [Rules for a branch](https://docs.github.com/en/rest/repos/rules#get-rules-for-a-branch) lists `merge_queue` for rulesets.
- [Installation token](https://docs.github.com/en/rest/apps/apps#create-an-installation-access-token-for-an-app) accepts repositories
  and permissions.
- [gitleaks](https://github.com/gitleaks/gitleaks) exits 1 for a leak and for an error unless `--exit-code` differs;
  `--ignore-gitleaks-allow` disables inline waivers; the project now takes security patches only.

**Lessons applied.** An "only the Owner" claim is tested on every runner and flag state
(`2026-11-10-a-copy-sentence-that-promises-enforcement-must-be-checked-on-every-runner-and-flag-state.md`). One verified workspace id
reaches every step (`2026-11-11-the-owner-check-read-one-workspace-while-the-tools-acted-on-another.md`). New functions revoke `anon`
and `authenticated` by name (`2026-07-10-supabase-default-privileges-defeat-revoke-from-public.md`). An append-only trigger must not
block retention or erasure (`2026-05-15-worm-trigger-blocks-pg-cron-retention-sweep.md`,
`2026-05-25-art17-cascade-deadlock-and-worm-trigger-carveout.md`). No fallback merge
(`2026-03-19-ci-squash-fallback-bypasses-merge-gates.md`). The card shows everything it binds
(`2026-12-26-the-parser-accepted-what-the-card-was-never-checked-to-show.md`). Every guard has a row that proves it can fail
(`2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md`).

**Stack detectors.** `stack=nextjs` (`app_dirs=apps/web-platform`); Mastra: none; `AI_CHAT_SCREEN=no reason=no-ai-sdk`. The change adds
to a chat screen, so the chat UI skill applies all the same.

**Related.** #12668, #11637, #13618, #14892, #14896, #9601; pull requests #14895 (this one) and #14898.

**Open questions (research not found):** whether GitHub's merge state reflects commit statuses the App may not read; which App
permission GraphQL `mergeQueue` needs; the answer to a merge call on a queue branch; whether an App without `workflows` is refused when
a merge brings in a workflow file; whether gitleaks reads commit messages and a bare repository.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react`
- `soleur:ai-elements`: Load skill soleur:ai-elements before writing any chat or agent UI. First task of Phases 4 and 7.

## Proposed Solution

### One uncarded push, step by step

1. **Gate.** `runApprovalGate` (`server/approval/gate-flow.ts`), after canonicalization and before `reserveSlot`, asks an optional
   `publish` dependency for a decision. Only `server/cc-dispatcher.ts` supplies it, and only when the broker posture is `admitted`.
   No dependency, flag off, setting off, an error or a timeout all mean today's card.
2. **Branch.** If the agent named the conversation's active branch, the uncarded path applies. Any other branch gets today's card; a
   branch is never rewritten silently. Soleur chooses a new name for each pull request, with a random suffix and no conversation id, and
   tells the agent.
3. **Grant.** `putPublishGrant` stores `origin: "publish"`, the commit and the branch, for 120 s. It accepts only the push and pull
   request tools. Every other handler refuses any origin but `approval`.
4. **Copy, base, scan, CI check** inside `pushApproved` (`server/push-branch.ts`). The scan has its own 60 s, outside the 240 s
   preparation limit, and the push keeps its process-wide place until the scan ends.
5. **Repository check**, as today. Also refuse if the conversation's pull request has auto-merge armed, or if that cannot be read.
6. **Live tip.** Read the branch's tip on GitHub. It must be an ancestor of the commit being pushed. If not, refuse and tell the agent to
   fetch, merge the branch and push again. This also covers "Update branch" and edits made on GitHub.
7. **Authorize.** `authorize_uncarded_push` re-checks Owner, membership, setting, grant, stop and pause, and that the workspace has one
   member and the requester is an Owner; counts; and inserts the audit row as `started`. One `started` row per conversation.
8. **Token**, limited to the repository and `contents: write`.
9. **Push** with `--force-with-lease=refs/heads/<branch>:<live tip>`, empty on the first push. If the name already exists on GitHub before
   our first push, today's card.
10. **Settle.** `settle_uncarded_push` records the outcome and the pushed commit, then the conversation line is written. After a crash the
    row stays `started`; the next push, or the expiry job after 15 minutes, reads the tip and settles it.

### When a late check needs a card

The gate has already said "no card" when step 4 finds a reason for one. The handler then pushes nothing and stores a note beside the
execution grants, keyed by commit: `todays_card` or `publishing_card`, a closed reason, and the workflows and environments the card must
name. The agent repeats the same call, and the gate raises that card.

- A note can only make the gate ask. It can never skip a card.
- The gate raises a publishing card only from such a note or from a row of the table below, so the Owner is asked after a clean scan.
- The publishing card binds repository, visibility, workflows and environments, not the commit, so a repeat after a late approval matches.
- A lost note means the checks run again and write it again. The scan and CI check always run again before an uncarded push.

### What counts as new, and what is scanned

- Base: GitHub's default-branch head if the copy has it; otherwise the workspace's `refs/remotes/origin/<default>`, read as data, and
  used only if `GET /compare/<default>...<sha>` answers `behind` or `identical` with `ahead_by` 0. Otherwise: today's card.
- Excluded from the scan: the confirmed base and the live tip.
- Every object of `rev-list --objects <sha> --not <excluded>`, commit objects included, plus the names in new tree objects. Never a
  diff, and never the scanner's `git` mode, which misses content added inside a merge.
- The pull request's title and body are scanned before it is opened. A hit there opens nothing and pauses nothing; the agent may reword.
- A value is not new if it is anywhere in the confirmed base **and** the same rule flags it there. The search stops at 200 MiB or 20 s;
  past that, it stays a hit.
- Limits, all starting values: 20 MiB of new content, 20,000 objects, 1,000 commits, 60 s. Over a limit, or an archive or compressed
  file: today's card, not a hit.

### After a hit

The push stops before a token exists and the conversation is paused. The gate also refuses its carded pushes to other branches. A push
to the active branch then runs the checks only: if they are clean, it pushes nothing and leads to a publishing card, and approval
clears the pause.

A card never overrides a hit. For a false alarm that is not in the base, the way out is the Owner turning the setting off, which
restores today's cards. Only the Owner is told this, not the agent. The message names a category and, within the limits of spec TR4, the
file. It gives no line number, excerpt, length or hash.

### Why pushing ended, and what restarts it

| Reason | Restarted by | Also resets |
|---|---|---|
| Stop in the conversation | Publishing card, in private repositories too | Stop |
| Secret found | Clean check, then publishing card | Pause |
| 7 days or 100 pushes | Publishing card that says why | Limits |
| Pull request merged or closed | Publishing card where one was needed before, else nothing | Branch, limits |
| A workflow or environment was added | Publishing card that names it | Limits |
| Visibility changed or unknown | Publishing card | Limits |
| Card denied or expired | The user asks again: new publishing card | Nothing |
| Setting turned off | An Owner turns it on | Earlier grants stay ended |
| The Owner who turned it on lost the role | A current Owner turns it on | Earlier grants stay ended |
| A second member joined | Not in this version | — |
| Requester removed, or repository changed | New conversation | — |

While stopped, denied or past a limit, the gate raises a publishing card, not a card for one push. While the setting is off, or its Owner
is gone, today's cards apply. A private repository without a publishing card has no end date, but the cap of 100 still applies.

### Merge

`github_merge_pull_request`, a platform tool in web conversations, always with a card, only in a one-member workspace. Before the card and
again just before the call, one GraphQL read returns head, base, draft, state, auto-merge, `reviewDecision` and `mergeStateStatus`.
Anything but `CLEAN`, a failing or pending check run, a queue, or an unknown answer refuses, with one message per state:

| State | What the person is told |
|---|---|
| Checks running or failing | Which, a link, and to ask again when they finish. No card is shown. |
| `REVIEW_REQUIRED` | GitHub needs their review; a link; they can merge there. Soleur never submits a review. |
| `CHANGES_REQUESTED`, or `BLOCKED` for another reason | GitHub is blocking the merge, with a link and no invented reason |
| Merge queue, or permission missing | Merge on GitHub, or accept the permission |
| No check runs for 120 s after the commit reached GitHub | A card that says "Soleur found no check runs" |

The call is GitHub's synchronous REST merge with `sha`. A 405 or 409 is final. After a timeout or a 5xx the tool never merges again: it reads
the pull request three times over 30 s and shows "Merged", "Not merged" or "Soleur can't tell" with a link; the expiry job reads it again.
A late approval works as today: nothing merges until the agent is asked again, and an approval is not spent if the first read is not clean.

### Data

| Table | Holds | Notes |
|---|---|---|
| `workspace_publish_setting` | one row per time an Owner turns the setting on: who, when, who turned it off, when | the authority for pushes that needed no publishing card; off with more than one member |
| `conversation_publish_state` | stop and pause state | one row per conversation, deleted with it |
| `conversation_publish_branch` | repository, branch, last pushed commit, pull request number | at most one active row per conversation, deleted with it; the only place the branch name is stored |
| `publish_grant` | the consumed approval, repository, count, end time and reason | 7 days, 100 pushes; written in the transaction that consumes the approval; ends when its pull request is merged or closed |
| `agent_publish_event` | workspace, conversation, requester, authority kind and id, repository, action, old and new commit, pull request number, scan verdict and version, outcome, `record_only`, times | push, pull request, merge, stop and refused attempts; no branch name, text, title or matched value |

Clients have no table access; Owners read through functions. In the event and grant tables `conversation_id` has no foreign key; in the
two `conversation_` tables it cascades. No column has a RESTRICT foreign key to a user or workspace. Rows are write-once except for
settling, erasure and retention. If a row cannot be written, the push or merge does not run.

```mermaid
erDiagram
  workspace_publish_setting ||--o{ agent_publish_event : "authorises"
  publish_grant ||--o{ agent_publish_event : "authorises"
  approval_request ||--o| publish_grant : "opens"
  approval_request ||--o{ agent_publish_event : "authorises a merge"
  conversation_publish_state ||--o{ conversation_publish_branch : "governs"
  conversation_publish_state ||--o{ publish_grant : "is covered by"
```

## Implementation Phases

Each phase after 0 is one pull request from a fresh main: eight in all. Tests come first in every phase.

### Phase 0: Measure, and record the decision (can start before #12668)

- 0.1 In a throwaway private repository: one failing commit status and no check run. Read `mergeStateStatus` without and with
  `statuses`, then with the App that customer sessions use. Repeat for a pull request that waits for a required review, reading
  `reviewDecision` too.

  | Result without the permission | Decision |
  |---|---|
  | `UNSTABLE` | The merge state is the gate. No App change. |
  | `CLEAN`, `UNKNOWN` or an error | Add `statuses: read` to the App after a CLO check. An installation that has not accepted it keeps today's cards, gets no merge card, and is told why. |

- 0.2 Read GraphQL `mergeQueue(branch)` and `isMergeQueueEnabled` with an App token on a repository whose queue uses classic protection. If
  neither shows the queue, use the REST rules alone and treat a 405 as "merge this on GitHub".
- 0.3 Push a workflow change with an App token; merge a pull request that contains one; push a branch that merged workflow changes from
  the default branch. Record all three answers.
- 0.4 Connect a private repository to a hosting service, push a branch, and read `GET /environments`. Record what a repository without
  environments returns; only that exact answer may count as "none".
- 0.5 Write the new ADR as `proposed`, with the measurements.

### Phase 1: Scoped tokens on today's push (live for everyone)

- `gitWithInstallationAuth` and the sealed push in `server/git-auth.ts` ask for `contents: write` on the one repository when they push.
  `createPullRequest` asks for `pull_requests: write`. Each permission is checked against GitHub's per-endpoint table.
- Ships alone and is watched for 24 hours. Rollback is a revert.
- Tests: a private repository that allows forking still pushes; the token names one repository; other `gitWithInstallationAuth`
  callers keep what they need.

### Phase 2: Broker refusals (after #14898)

- `server/credential-broker/classify.ts` refuses, card or not: `main`, `master`, refs outside `refs/heads/`, deletes, more than one
  update, every push option.
- The session's scope carries the default branch, read once at admission. The classifier refuses it, and refuses every push when it is
  unknown. The fallback to `"main"` in `server/agent-runner.ts` is not used here.

### Phase 3: Pull request tool in web conversations (flag `merge-tool`, off)

- `create_pull_request` gains a grant check, a stored default base instead of the literal `"main"`, and a check for an open pull request
  from the same branch: it returns the existing number and link. It is registered in web conversations with today's card.
- The broker notice and its test stay as they are. The prompt names the tool only when it is registered.

### Phase 4: Merge tool and merge card (flag `merge-tool`, off)

- `server/github-merge-state.ts` (merge state, review state, check runs, queue) and `server/github-merge.ts` (the call and the re-read).
- `github_merge_pull_request` follows ADR-309 § "Adding a gated tool", all seven steps. The approval binds repository, pull request,
  head, base, method and commit message. It refuses in a workspace with more than one member, before the card and before the call.
- The card follows frames 01 and 02 without 02B, 02C and the one-hour block of 02I. "Waiting for GitHub" (02F) appears only once the call
  has started. Change flags (sign-in, payments, data, dependencies, deployment) come from file paths, with "it can miss something".
- The app's dark muted text (`#6a6a6a`) is too faint for small labels, 3.3 to 3.7:1. The cards use a lighter value.

### Phase 5: Scanner (nothing calls it)

- gitleaks 8.30.1 as a verified stage in `Dockerfile`, copied to `/app/bin/gitleaks`, root-owned.
- `server/push-new-objects.ts` (base and object list) and `server/push-secret-scan.ts` (prepare, run, judge, compare with the base).
- Objects are written under neutral names in 64 KiB windows with 8 KiB overlap, behind a fixed text line and before a per-run canary.
  A blob with NUL bytes also gets a copy without them.
- Runs in `dir` mode in bubblewrap without network, 512 MiB, 60 s, with the server's config, `--ignore-gitleaks-allow`, a missing
  ignore file and `--exit-code 42`. Clean means: exit 42, a valid report, every canary found, nothing else.
- The report is not redacted, because the base comparison needs the value. It stays in the private run directory, is compared in memory
  and is deleted with the run. The scanner's output is never logged.

### Phase 6: Records and controls (flag `uncarded-push`, off)

- Migration with the five tables, their functions, and `LAWFUL_BASIS` and `RETENTION` notes. Functions revoke `anon` and `authenticated`
  by name unless a signed-in Owner calls them.
- Retention: events 36 months after creation, `record_only` events 12 months, grants and settings 36 months after they end, in
  `cron-approval-expiry.ts`, at most once a day. The same job settles `started` rows older than 15 minutes.
- Data export for all five tables, with `SELECT` for `service_role` in the same migration. Erasure as for `approval_request`: ids
  cleared and live grants ended, or all rows deleted for a personal workspace with no member left. It runs after
  `anonymise_workspace_members`; a failure aborts the deletion. A repository owner name that is the erased person's login is cleared.
- Workspace setting with a confirmation (frame 07). It cannot be turned on with more than one member, and counts as on only while the
  Owner who turned it on is still an Owner. Turning it off is the workspace stop.
- Stop control for the conversation.
- The merge tool writes its event from here on. The `merge-tool` flag is not turned on before this phase is merged.
- Legal records of the same pull request: see GDPR.

### Phase 6b: Record only (flag `uncarded-push` on, setting off, one Jikigai workspace)

- On carded pushes there, `pushApproved` runs the real order: copy, base, scan, CI check, authorize, push, settle. The approval is the
  authority, and rows are marked `record_only`.
- It never refuses, pauses or changes a push. A failure is recorded and the push continues. All added checks share 90 s.
- `server/push-ci-exposure.ts` reads the pushed commit's tree and the default branch for workflows that can use a secret, identity
  token, write token or self-hosted runner, and GitHub's list of environments. An unreadable file or list counts as a match.
- A hit is told to the requester and the Owner at once: "This push went out and may contain a secret. Replace the key now." Breach triage
  starts then.
- **Phase 7 merges only after** at least 20 recorded pushes, every row settled, every fallback reason counted, at most 10% fallbacks, at
  most 1 in 20 false alarms, and every hit looked at.

### Phase 7: Uncarded push and pull request (flag `uncarded-push` and setting, off)

- The gate decision, the notes, the grant origins, server-named branches and the check-only run while paused. Record-only mode is
  removed, so "setting off" means exactly today's behaviour.
- The publishing card (frames 03 and 04, plus unknown visibility and decided states) as its own canonical action under a name that is not
  a tool. It covers one branch and one pull request (Owner's decision, 2026-12-29).
- A commit that changes `.github/workflows` compared with the confirmed base: refused before any card if Phase 0.3 shows that GitHub
  refuses it, and the agent is told to push the rest; otherwise today's card. `.github/actions` always gets today's card.
- The conversation line: a `messages` row with a new `message_kind`, live and after a reload (frame 05).
- `PUSH_DISCLOSURE` (`lib/web-egress-disclosure.ts`) becomes conditional.

## Files to Create

Paths are under `apps/web-platform/` unless they start with another root. Migration and ADR numbers are provisional.

| Phase | Files |
|---|---|
| 0 | `knowledge-base/engineering/architecture/decisions/ADR-360-uncarded-publishing-to-a-server-named-branch.md` |
| 4 | `server/github-merge-state.ts`, `server/github-merge.ts`, `components/chat/merge-approval-card.tsx`, `supabase/migrations/214_approval_request_merge.sql` with its down file and `supabase/verify/214_approval_request_merge.sql`, `test/github-merge-state.test.ts`, `test/github-merge.test.ts`, `test/approval/merge-card.test.tsx` |
| 5 | `server/push-new-objects.ts`, `server/push-secret-scan.ts`, `server/push-secret-scan.toml`, `test/push-new-objects.test.ts`, `test/push-secret-scan.test.ts`, `test/dockerfile-gitleaks-install.test.ts` |
| 6 | `supabase/migrations/215_agent_publishing_records.sql` with its down file and `supabase/verify/215_agent_publishing_records.sql`, `server/publish/records.ts`, `server/publish/settle.ts`, `server/publish/setting.ts`, `server/publish/ops.ts`, `app/api/workspace/publish-setting/route.ts`, `app/api/conversations/[id]/publish-stop/route.ts`, `components/settings/publish-setting-toggle.tsx`, `scripts/probe-publish-ops.sh`, `test/publish-records.tenant-isolation.test.ts`, `test/publish-setting.test.ts`, `test/server/account-delete-publish-records.test.ts` |
| 6b | `server/push-ci-exposure.ts`, `server/publish/record-only.ts`, `test/push-ci-exposure.test.ts`, `test/publish-record-only.test.ts` |
| 7 | `supabase/migrations/216_push_line_and_publish_approval.sql` with its down file and `supabase/verify/216_push_line_and_publish_approval.sql`, `server/publish/decision.ts`, `server/publish/card-notes.ts`, `server/messages/insert-push-line.ts`, `components/chat/publish-approval-card.tsx`, `components/chat/push-line.tsx`, `test/publish-decision.test.ts`, `test/publish-restart-table.test.ts`, `test/uncarded-push-order.test.ts`, `test/push-line.test.tsx` |

## Files to Edit

| Phase | Files |
|---|---|
| 1 | `server/git-auth.ts`, `server/github-app.ts`, `test/github-app-token-scope.test.ts`, `test/github-app-pr.test.ts` |
| 2 | `server/credential-broker/classify.ts`, `server/credential-broker/session-scope.ts`, `server/credential-broker/vend-agent-text.ts`, `server/approval/canonical.ts`, `test/credential-broker/classify.test.ts`, `test/credential-broker/receive-pack.test.ts`, `test/approval-guard1-mutation.test.sh` |
| 3 | `server/github-tools.ts`, `server/cc-github-push.ts`, `server/cc-dispatcher.ts`, `lib/feature-flags/server.ts`, `.env.example`, `plugins/soleur/skills/flag-set-role/scripts/flip.sh`, `test/approval/runner-census.test.ts`, `test/cc-github-read-permission.test.ts` |
| 4 | `server/approval/tools.ts`, `server/approval/canonical.ts`, `server/approval/render.ts`, `server/approval/gate.ts`, `server/approval/card-frame.ts`, `server/tool-tiers.ts`, `server/tool-labels.ts`, `server/github-tools.ts`, `server/cc-github-push.ts`, `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/approval-copy.ts`, `components/chat/approval-request-card.tsx`, `components/approvals/approval-landing.tsx`, `test/helpers/expected-tool-tiers.ts`, `test/approval/tools-census.test.ts`, `test/approval/canonical-schema-drift.test.ts` |
| 5 | `Dockerfile` |
| 6 | `server/inngest/functions/cron-approval-expiry.ts`, `server/dsar-export-allowlist.ts`, `server/dsar-export.ts`, `server/account-delete.ts`, `infra/mu1-cleanup-guard.mjs`, `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `supabase/verify/174_api_data_grants_snapshot.sql`, `test/rls-fuzz/table-grants.ts`, `test/rls-fuzz/targets.ts`, `test/rls-fuzz/rpc-cases.ts`, `test/helpers/tenant-isolation-teardown.ts`, `lib/feature-flags/server.ts`, `.env.example`, `plugins/soleur/skills/flag-set-role/scripts/flip.sh`, `server/github-merge.ts`, `app/(dashboard)/dashboard/settings/scope-grants/page.tsx`, `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md` |
| 6b | `server/push-branch.ts`, `server/approved-push-runs.ts`, `server/approved-push-store.ts`, `server/cc-github-push.ts` |
| 7 | `server/approval/gate-flow.ts`, `server/approval/grants.ts`, `server/approval/tools.ts`, `server/approval/canonical.ts`, `server/approval/render.ts`, `server/push-branch.ts`, `server/approved-push-runs.ts`, `server/approved-push-store.ts`, `server/github-tools.ts`, `server/cc-github-push.ts`, `server/cc-dispatcher.ts`, `server/api-messages.ts`, `lib/ws-client.ts`, `lib/ws-zod-schemas.ts`, `lib/chat-state-machine.ts`, `lib/types.ts`, `lib/web-egress-disclosure.ts`, `lib/approval-copy.ts`, the three ADRs and the C4 files named below |

## Open Code-Review Overlap

106 open code-review issues were searched for the planned files. Four name one:

- #3243 (split `cc-dispatcher.ts` into modules): **acknowledge.** New code goes into new modules; the dispatcher only wires them.
- #3242 (raw tool name on a WebSocket event): **acknowledge.** A different event; this change does not touch it.
- #2246 (knowledge-base polish that names `github-app.ts`): **acknowledge.** A different part of that file.
- #3289 (a tool for reading conversation messages): **acknowledge.** The push line is a normal `messages` row, so that tool will see it.

## User-Brand Impact

- **If this lands broken, the user experiences:** a merge card that shows passing checks for a change that breaks their live product,
  because some results are hidden from Soleur or because the Owner approved without understanding it (Guard 3, Phase 0.1); or a
  conversation whose pushes are all refused.
- **If Phase 1 lands broken, the user experiences:** agents in every workspace that can no longer push, since that phase has no flag.
- **If this leaks, the user's data and credentials are exposed via:** an uncarded push of customer data or a secret to a public
  repository (Guard 2); a changed test that sends CI secrets out (Guard 5); or a preview that a hosting service publishes from a branch
  push, also for a private repository. The scan does not look for personal data or private text.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one public push of one customer's secret cannot be taken back, so one user is enough.

CPO sign-off is required before `soleur:work` starts. `soleur:engineering:review:user-impact-reviewer` runs at review.

## GDPR

- **Phase 6, same pull request:** a new Article 30 entry that names all five tables and both purposes (authorising pushes; measuring the scan) (Processing Activity 44 is next, provisional), conditioned on the
  first row; the export and erasure entries; a dated open row in `compliance-posture.md`; a CLO review file in
  `knowledge-base/legal/audits/`. Nothing under `docs/legal/` changes.
- **Phase 6b starts the processing.** Before its first row: Phase 6 merged, the interest assessment for both purposes, part 1 of the DPIA
  addendum (record only), the member notice delivered and recorded, and a recorded erasure run. Its rows are kept 12 months.
- **Phases 4 and 7:** a conditional amendment to Processing Activity 38, which says "one of eight platform tools".
- Remaining rows are described as "de-linked", never "anonymous". The 36 months go on the list of questions for outside counsel.

### Before turning it on

| For | Needed |
|---|---|
| A Jikigai trial workspace | All phases merged. Private repository, no merge queue, and a note of whether a hosting service is connected to it. **One member only**, enforced in code. The broker on for at least an hour, so older tokens have expired. Part 2 of the DPIA addendum. Final card texts approved by the copywriter and the CLO. Stop tested on the live host. The Phase 0 measurement repeated with the customer App. |
| A customer | All of the above. The full DPIA and counsel's answer to Q-1 of the 2026-11-18 memo. Live policies, terms and their mirrors. The approval-queue screening and interest assessment. An `Auto` grant for the named action class; the publishing card does not replace it. The AI CTO page and the pages that describe approval the same way say that approval can also be given on a card. A public-repository trial before any customer uses a public repository. |
| A workspace with more than one member | The open limb of #14596 closed. A list for the Owner of the conversations that can push, with Stop (the CLO's ruling L6 says what it may show). A notice to the requester when a late approval comes. |

### Texts fixed by the CLO

- Private-repository card: "People and apps with access to this repository can read what is pushed. If a hosting service is connected to it,
  that service may also publish a preview that other people can open. Soleur does not check for this."
- Setting confirmation: "If a hosting service is connected to a repository, each push may publish a preview of the work, even when the
  repository is private. Soleur does not check for this. Check the settings of your hosting service first." It also says that some
  repositories must be merged on GitHub: those with a merge queue or a required review.
- If a repository lists environments, the card names them; that is a warning sign, not a check for previews.

### Trial and decision

- **Where:** a private Jikigai repository with weekly work. None has it today: the last push to a private repository in the organisation
  was on 2026-12-02 (read 2026-12-28), so the Owner names one, or moves work to one, before the trial.
- **How long:** at least 4 weeks and 20 merged pull requests.
- **Who decides:** the Owner, on the figures below. #14893 stays open until then.
- **Not tested by this trial:** the publishing card for a public repository, and whether a non-technical founder understands the merge
  card. Both are tested before a customer needs them: a public-repository trial, and 5 founders reading a made-up card.

| Measure | Needed to go on to customers |
|---|---|
| Push to a wrong branch, merge without approval, push after a stop | 0; one stops the trial |
| A real secret or customer data in an uncarded push (every push is checked afterwards) | 0; one stops the trial |
| Planted secrets in supported formats, on the live host | all stopped, no trace in rows, logs or notifications |
| Uncarded pushes with a settled row and a conversation line | 100% |
| Cards per merged pull request, merge card included | median at most 1, or 2 with a publishing card, and below the figure before |
| Tasks interrupted by a false secret hit | at most 1 in 20 |
| Pushes that fall back to a card | at most 1 in 10, with the reason recorded |
| Merges refused although GitHub would allow them | at most 1 in 10 |
| Time from card to approval; approved merges later undone; grants that reach a limit | recorded, no threshold yet |

The figures are the CPO's proposals, not measurements. Two trackers are opened when Phase 7 merges: the trial, and enabling customers.

## Infrastructure (IaC)

### Terraform changes

One `sentry_alert` in `infra/sentry/issue-alerts.tf` for the publishing events below. No new provider, root, host or secret. The two flags
are created with `soleur:flag-create`.

### Apply path

The existing Sentry apply workflow on merge. The scanner reaches hosts in the normal image release. No downtime.

### Distinctness / drift safeguards

Flags are off in dev and production. `infra/sentry/alert-reference.json` and the alert count in `model.c4` change with the alert.

### Vendor-tier reality check

No new vendor and no paid tier.

## Observability

```yaml
liveness_signal:
  what: "Sentry cron monitor scheduled-approval-expiry, which also covers retention of the new tables; one publishing outcome line per attempt"
  cadence: "every 5 minutes for the monitor; per attempt for the line"
  alert_target: "Sentry issue, emailed to the operator"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf and apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "Sentry web-platform project, SENTRY_DSN"
  fail_loud: "publish_push, publish_pr and publish_merge outcome lines on stdout carry stage, reason and class; errors also go to Sentry with the same tags"
failure_modes:
  - mode: "the scanner cannot run, or a canary is missing"
    detection: "outcome line from the server process with stage=scan, reason (timeout, memory, exit, report, canary) and scanner version"
    alert_route: "Sentry alert on op publish-scan-failed"
  - mode: "a row stays started"
    detection: "the expiry job settles started rows older than 15 minutes from the tip on GitHub and counts those it cannot"
    alert_route: "Sentry alert on op publish-unsettled"
  - mode: "authorize or settle fails in the database"
    detection: "outcome line with stage=authorize or settle and the SQLSTATE class"
    alert_route: "Sentry alert on op publish-record-failed"
  - mode: "a merge ran and its event was not settled"
    detection: "stage=settle on publish_merge with the HTTP status of the merge call"
    alert_route: "Sentry alert on op publish-record-failed"
  - mode: "scoped tokens break live pushes (Phase 1)"
    detection: "approved_push outcome lines with class mint_failed or a 403 class, compared with the previous 7 days"
    alert_route: "the existing push-failed Sentry reports"
logs:
  where: "container stdout to Better Stack through Vector"
  retention: "the Better Stack source retention already in force"
discoverability_test:
  command: "bash apps/web-platform/scripts/probe-publish-ops.sh"
  expected_output: "publish-ops: ok"
  credentials_required: "Sentry issue read on the web-platform project: these events have no public surface, so no unauthenticated probe can read them"
```

Outcome lines are plain text ending in a space and `{}`, like today's `approved_push` line: the log shipper drops JSON lines below warning level and
keeps lines that are not JSON. No commit text, diff, title, path, branch name or matched value appears in any line or event.

## Architecture Decision (ADR/C4)

### ADR

- **New, provisional ADR-360:** uncarded publishing exists only through the platform push tool, to a server-named branch, after a scan and
  an authorize step; a merge always needs its own approval. Written in Phase 0 as `proposed`, `adopting` from Phase 7, `accepted` after
  the Jikigai trial.
- **ADR-309:** invariant 2 gains one exception (a consumed publishing approval opens a bounded grant); invariant 8 states that a grant is
  not "approve all"; the tool list grows. In Phases 4 and 7.
- **ADR-311 and ADR-325:** a pointer, and the Phase 2 refusals. The broker keeps an approval per write.

### C4 views

All three files were searched for actors, systems and stores this change touches; the implementer reads each in full before editing.
Already modelled: the Owner (`founder`), GitHub (`github`), `approvalStore`, and the edges from `webapp` and `engine` to it. Changes in
`model.c4`, with the matching include in `views.c4`:

- a database `publishStore` for the five tables (Phase 6), with edges from `webapp` and `engine`;
- `approvalStore`: "eight gated agent tools" becomes stale in Phase 4, and "single-use" needs the publishing exception in Phase 7;
- the `engine` to GitHub relationship: uncarded pushes and approved merges;
- the alert count, checked by `plugins/soleur/test/c4-count-parity.test.sh` (13 of 13 pass today).

### Sequencing

The decision becomes true in Phase 7. The ADR says so until then.

## Encryption Posture

```yaml
at_rest:
  - store: "supabase.prd (five new tables)"
    mechanism: "provider-managed:supabase-postgres-aes256"
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "scripts/encryption-posture-ledger.json, store supabase.prd; https://supabase.com/docs/guides/security"
    defends_against: "a stolen disk or raw storage snapshot at the provider"
    does_not_defend: "a leaked service-role key, a row-level security mistake, or provider access"
    disclosed_as: "not-publicly-claimed"
    live_verification: "unavailable:provider-managed"
  - store: "prepared scan input and the scanner report on the web host, deleted when the run ends"
    mechanism: plaintext-exception
    pqc_status: plaintext-exception
    evidence: "same per-run directory as today's approved push copy (server/approved-push-store.ts)"
    defends_against: "nothing at rest; the directory is private to the server user and short-lived"
    does_not_defend: "a compromised web host, which can already read the workspace itself"
    disclosed_as: "not-publicly-claimed"
    live_verification: "available"
in_transit: []
exception:
  justification: "the scanner must read plaintext, and the same bytes already sit in the workspace on the same host"
  tracking_issue: "#14893"
  reevaluate_when: "the workspace volume gains its own encryption, or the scan moves off the host"
  expires_on: "2027-03-27"
```

No new network connection: GitHub and Supabase calls use the existing clients.

## Guard Contract

The person to defend against is a misled agent that controls the workspace, the commit, the tool arguments and the pull request text.

### Guard 1 — No push without scan and authorize

**Property.** Every push without its own approval has a clean scan of that commit and a `started` row before a token is requested.

**Assembly.** `putPublishGrant` is the only way in; `pushApproved` is the only code that pushes with such a grant. Both `putGrant` and
`putPublishGrant` are chokepoints, and every handler that calls `checkGrant` is in scope.

**Threat model.** Deliberate evasion. Accepted: a failed token request uses one count.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move authorize to after the token request (reorder, not delete) | RED |
| 2 | Move the scan to after authorize | RED |
| 3 | Make the scan step return clean without running | RED |
| 4 | Let a second handler (email, workflow start) accept `origin: "publish"` | RED |
| 5 | Drop the comparison of `args.branch` with the granted branch | RED |
| 6 | Suite edit: the fake scanner always says clean | RED |
| 7 | Let a note skip a card, or use a note for commit A on commit B | RED |
| 8 | Push when GitHub's tip is not an ancestor, or use the workspace's idea of the tip | RED |
| 9 | Ignore a second member in authorize | RED |
| 10 | Must pass: a second push after a merge from main, or after "Update branch" | GREEN |
| 11 | Must pass: a lost note still ends in a card | GREEN |

### Guard 2 — The scan sees everything new

**Property.** A clean verdict means every new object and name was given to a scanner that was working.

**Assembly.** `push-new-objects.ts` produces the only list; `push-secret-scan.ts` is its only reader and the only judge.

**Threat model.** Deliberate evasion. Accepted: unknown formats, disguised values, and secrets inside images or PDFs.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Treat exit 0 or a missing report as clean | RED |
| 2 | Stop checking the canary in the second and later files | RED |
| 3 | Trust `refs/remotes/origin/<default>` without asking GitHub | RED |
| 4 | Skip the parent check, so an edited `shallow` file hides a commit | RED |
| 5 | Scan a diff instead of objects (a secret added inside a merge) | RED |
| 6 | Drop the window overlap (a secret across a boundary) | RED |
| 7 | Read the repository's `.gitleaks.toml` or honour `gitleaks:allow` | RED |
| 8 | Suite edit: plant no secret in the fixtures | RED |
| 9 | Accept a value that is in the base but that the same rule does not flag there | RED |
| 10 | Let the report, the value or the scanner's output reach a log | RED |
| 11 | Must pass: a value anywhere in the confirmed base that the same rule flags there | GREEN |

### Guard 3 — No merge without approval of that state

**Property.** The merge call runs only with a consumed approval for that pull request, head and base, and a `CLEAN` state read just before.

**Assembly.** `github-merge.ts` holds the only agent-reachable merge call. Other routes are closed elsewhere: the shell token (#12668),
the broker's endpoint list, and Guard 4 for a push to the default branch.

**Threat model.** Deliberate evasion. Accepted: a base change between the last read and the call; a check that first reports after 120 s.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `sha` from the call | RED |
| 2 | Move the second state read to before the approval is consumed | RED |
| 3 | Accept `UNSTABLE`, `UNKNOWN` or `BLOCKED` | RED |
| 4 | Treat a GraphQL reply with `errors` as "no queue" | RED |
| 5 | Add a second merge call after a 405 or a timeout | RED |
| 6 | Add another merge endpoint to the broker's list | RED |
| 7 | Suite edit: the fake GitHub always answers `CLEAN` | RED |
| 8 | Spend the approval when the first read is not clean | RED |
| 9 | Ignore a second member | RED |
| 10 | Must pass: a clean pull request with no check runs, 120 s old | GREEN |

### Guard 4 — The broker never writes these refs

**Property.** No broker push updates the default branch, `main`, `master`, a ref outside `refs/heads/`, or more than one ref, or deletes one.

**Assembly.** The `receive-pack` arm of `classify.ts`, which every broker push passes before an approval is read.

**Threat model.** Deliberate evasion. Accepted: a default branch renamed during a session, until the next admission.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Check only the first update | RED |
| 2 | Compare the default branch by letter case or prefix | RED |
| 3 | Allow the push when the default branch is unknown | RED |
| 4 | Return early before the arm runs | RED |
| 5 | Suite edit: every fixture uses `main` as the default branch | RED |
| 6 | Must pass: a branch named `main-menu` with a card | GREEN |

### Guard 5 — CI that can use secrets needs a card

**Property.** No uncarded push starts a workflow that can use a secret, identity token, write token or self-hosted runner unless a
publishing card named that workflow.

**Assembly.** `push-ci-exposure.ts`, called at each push and at pull request open, over the pushed tree, the default branch and GitHub's
list of environments.

**Threat model.** Deliberate evasion. Accepted: a hosting service that does not report to GitHub, and scripts that an already named
workflow runs.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Treat an unreadable or oversized workflow as harmless | RED |
| 2 | Stop after the first workflow | RED |
| 3 | Read only the pushed tree (a `pull_request_target` workflow on the default branch) | RED |
| 4 | Ignore a new trigger on an already named workflow | RED |
| 5 | Suite edit: replace the workflow fixtures with empty files | RED |
| 6 | Treat an unreadable list of environments as empty | RED |
| 7 | Must pass: a workflow with read-only permissions and no secret | GREEN |

### Guard 6 — Record-only never changes a push

**Property.** In Phase 6b a carded push ends exactly as it would without the added checks.

**Assembly.** `record-only.ts` is the only caller of the scan, CI check, authorize and settle in that phase; Phase 7 deletes it.

**Threat model.** Accidental drift, not evasion: the card still decides.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Let a hit stop or pause the push | RED |
| 2 | Let a crash or timeout of an added check stop the push | RED |
| 3 | Drop the message to the requester and Owner after a hit | RED |
| 4 | Run it in a workspace without the flag | RED |
| 5 | Suite edit: every fixture has a clean scan | RED |
| 6 | Must pass: a carded push with a clean scan is recorded and pushed | GREEN |

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| An allow path in the broker | It cannot read every pushed object, and ADR-311 Decision 4 needs an approval per write |
| A reusable approval row | Breaks ADR-309 invariant 2 |
| Deciding in `permission-callback.ts` | Would duplicate the pinned commit, coverage check and fail-closed state of the gate |
| Running the checks inside the gate, or returning from the handler to the gate | The first holds a private copy open between gate and handler; the second has no way back in the code |
| One database step at the gate | Would record a push that has not been scanned |
| Our own regex list, or an outside scanning service | The first is weaker; the second would receive customer code |
| GitHub's asynchronous merge, or auto-merge | The first can enqueue by default; the second merges a state the Owner did not see |
| Uncarded push before the merge card | Leaves a period with uncarded pushes and no merge gate or stop control |

## Risks

- Phase 1 changes live pushes without a flag. It ships alone, with a revert ready.
- If Phase 0 shows that merge state hides commit statuses, some customers must accept a new App permission before they get a merge card.
- A repository that requires the founder's review on GitHub is merged there, not on our card. The brand guide's condition C3 may make this
  the normal case for the first partner; which GitHub setting C3 means is open.
- Every fallback to a card costs a second copy and a repeated call by the agent.
- After a hit, a broker push to another branch still works with its own card.
- A stale workspace scans more than it needs to, and may exceed the limits and fall back to a card.
- `jikig-ai/soleur` has a merge queue, so it gets no merge card in this version (#14896).
- 7 days, 100 pushes and the scan limits are starting values. The trial records how often each is reached.
- Migration, ADR and Article 30 numbers are provisional; re-check each before merging.
- A plan whose `## User-Brand Impact` section is empty or lacks a threshold fails `deepen-plan` Phase 4.6.

## Test Scenarios

- **First push, private repository, setting on:** the branch does not exist; the scan is clean; one `started` row, then `pushed`; one line in
  the conversation; no card.
- **Public repository:** the publishing card comes first; the next push needs no card; when the repository changes to private or back, the
  next push asks again.
- **Secret in an earlier commit, removed in the last one:** the push stops, no token is requested, the branch is paused.
- **After a hit:** a fixed commit is checked and not pushed; the next call raises the publishing card; approval clears the pause.
- **Secret in the pull request text:** the pull request is not opened and nothing is paused.
- **A late check needs a card:** nothing is pushed, the repeated call raises the right card, and a restart in between changes nothing.
- **"Update branch" on GitHub, then a push:** works after the agent merges the branch; a tip that is not an ancestor is refused.
- **Second task and undo in the same conversation:** each gets a new branch and pull request, and a new publishing card where one was
  needed before.
- **Each row of the restart table:** one test.
- **Second member joins:** the next push gets today's card and the merge tool refuses.
- **Edited `shallow` file, forged `origin/<default>`:** a card or a refusal, never an uncarded push.
- **Owner demoted between the gate and authorize:** no token is requested.
- **Process stops after the push:** the next push settles the old row from the remote tip.
- **Private repository that allows forking:** today's carded push still works with a limited token.
- **Merge:** head moved, base changed, check failing, check running, review required, queue present, queue unknown, draft, fork and
  auto-merge armed are each refused before the call; a 405 is final; a timeout leads to a re-read, never a second merge.
- **Record only:** a hit, a crash and a timeout each leave the carded push unchanged.
- **Broker:** `gh pr merge`, REST merge, auto-merge and a push to the default branch are refused in an admitted session.
- **Both flags off:** the registered tools and the prompt are byte-identical to before.
- **Account deletion:** the person's ids are cleared, live grants end, and a personal workspace's rows are gone.
- **Conversation deleted:** its state and branch rows are gone; its events stay without a branch name.

Component tests are `.test.tsx` under `test/`. Type check: `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`.

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Finance, Marketing

**Brainstorm-recommended specialists:** soleur:marketing:copywriter

### Engineering

**Status:** reviewed
**Assessment:** Two CTO rulings on 2026-12-28 (F1 to F6, G1 to G12), each checked against the code. They set the two-step authorize and
settle, the scan on prepared files, GitHub's merge state as the gate, the stored note for a late card, a branch per pull request, the
one-member rule and the record-only phase. Where the second ruling replaces the first, this plan follows the second.

### Legal

**Status:** reviewed
**Assessment:** Two CLO rulings on 2026-12-28 (L1 to L9): what records may hold, 36 and 12 months of retention, export and erasure, what must
exist before Phase 6b's first row, before the trial and before a customer, and the preview wording. This is an internal position; counsel's
answer to Q-1 is needed before a customer.

### Finance

**Status:** carried forward from the brainstorm
**Assessment:** No new vendor or paid tier.

### Marketing

**Status:** carried forward from the brainstorm
**Assessment:** No announcement while the feature is off. The AI CTO page and related pages change before the first customer.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed (partial)
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead
**Skipped specialists:** soleur:marketing:copywriter (final card texts are written in Phases 4 and 7; approval by the copywriter and the CLO is a condition for the trial)
**Pencil available:** yes

#### Findings

- The CPO signed off, with conditions B1 to B8. B1 and B3 to B8 are in this plan. The Owner decided against B2 (see Owner Decisions).
- The flow analysis found 17 gaps. The CTO closed them; the ones that need more than one member are conditions for lifting that rule.
- The Owner approved the wireframes in `knowledge-base/product/design/approvals/merge-and-publish-approval.pen`. A second pass aligns
  them with the later rulings.

## Owner Decisions

| Date | Question | Decision |
|---|---|---|
| 2026-12-28 | When does the merge card come? | From the start |
| 2026-12-28 | Public repositories | One publishing card per conversation, with a tested scan before every push |
| 2026-12-28 | Order | #12668, then the broker in a Jikigai workspace and the card count, then this feature |
| 2026-12-29 | How many cards must a task need today? | No pass mark: the count is recorded only. The CPO had proposed 3 |
| 2026-12-29 | What does one publishing approval cover? | One pull request; a later one in the same conversation asks again. This narrows the 2026-12-28 decision, and replaces the CTO's ruling G4 on that point |
| 2026-12-29 | A check of the Owner's own | None |

Still to decide before the trial: which private repository it uses.

## Scope Check

### Ask Mapping

| # | User ask (verbatim, issue #14893 unless marked) | Plan item | Status |
|---|---|---|---|
| 1 | "Let the agent push to its own feature branch and open or update its pull request without an approval card each time" | Phase 7 | mapped; editing a title or body: descoped — justification: later pushes already update the pull request, and text edits publish unscanned words; #14896 |
| 2 | "ask the owner to approve **the merge**" | Phase 4 | mapped |
| 3 | "confirm it with a test" (workflow changes) | Phase 0.3 | mapped |
| 4 | "Decide whether those pushes still need a card." | Phases 6b and 7, Guard 5 | mapped |
| 5 | "The secret scan must run on the server before the push, and a hit must stop it." | Phase 5, Guard 2 | mapped |
| 6 | "Limit it to the session's repositories and to a branch the server chose, not the agent." | Phases 1 and 7, Guard 1 | mapped |
| 7 | "refuse pushes to the default branch, and refuse a merge by any route without the card" | Phases 2 and 4, Guards 3 and 4 | mapped; the shell token is #12668 |
| 8 | "If the head moves after the approval, the merge is refused and the owner is asked again." | Phase 4, Guard 3 | mapped |
| 9 | "A push without a card still leaves an audit row, and the conversation shows what was pushed and where." | Phases 6 and 7 | mapped |
| 10 | "decide: card or refusal" (force push, deletes) | Refused by the broker (Phase 2) and by the platform push (Guard 1) | mapped |
| 11 | "Read the cards-per-task figure from the trial run" | Condition for building | mapped |
| 12 | "Security review of the six points above, then a CTO ruling." | Domain Review | mapped |
| 13 | "those need an amendment" | Architecture Decision | mapped |
| 14 | "check which sentences change" | GDPR | mapped |
| 15 | "Apply the same rule to the broker path and to the web app's own GitHub tools, so the two do not differ." | Refusals in Phase 2 | partly; uncarded broker writes: descoped — justification: the broker cannot read every object in a push, so the scan could not run before it |
| 16 | "Ship it switched off, with its own switch per workspace. Jikigai's own workspaces first." | Phases 3 and 6, "Before turning it on" | mapped |
| 17 | "Merge card from the start" [brainstorm answer] | Phase 4 before Phase 7 | mapped |
| 18 | "One card per conversation" [brainstorm answer] | Phase 7 | mapped; narrowed by "One pull request" [plan answer] |
| 19 | "Close the gap first" [brainstorm answer] | `blocked_by` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 0 | ask 3 | asked |
| Phase 1, scoped tokens | — | inferred — justification: a push token for the whole installation makes ask 6 untrue |
| Phase 2, broker refusals | asks 7, 10, 15 | asked |
| Phase 3, pull request tool | ask 1 | asked |
| Phase 4, merge tool and card | asks 2, 8, 17 | asked |
| Phase 5, scanner | ask 5 | asked |
| Phase 6, event table and setting | asks 9, 16 | asked |
| Phase 6, retention, export, erasure | — | inferred — justification: the new tables hold personal data (CLO ruling L2) |
| Phase 6b, record only | — | inferred — justification: the scan limits and false-alarm rate are unmeasured, and this measures them while a card still decides (CTO ruling G10) |
| Phase 7, uncarded push, publishing card, CI check | asks 1, 4, 18 | asked |
| Sentry alert and probe script | — | inferred — justification: `hr-observability-as-plan-quality-gate` |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `plugins/soleur`, `knowledge-base`
- Planned files: 101 | Estimated changed lines: about 8,000 (rough, not measured)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — one pull request for each of Phases 1 to 7 and 6b, plus the measuring task

## Acceptance Criteria

### Before each pull request merges

- [ ] Every row of the guard's mutation matrix in that phase turns the named suite red, and every "must pass" row stays green.
- [ ] With both flags off, a test shows the registered tools and the prompt are byte-identical to the previous main.
- [ ] Phase 1: a carded push to a private repository that allows forking succeeds with a token that names one repository.
- [ ] Phase 2: broker pushes to the default branch, `main`, `master`, a tag, a delete and a two-ref push are refused with an approval present.
- [ ] Phase 4: no merge call is made for a moved head, a changed base, a queue, a required review, or a failing, pending or unknown state;
      each has its message.
- [ ] Phase 5: a planted secret is found in an earlier commit, in a merge, across a window boundary, in a file name and in a commit message.
- [ ] Phase 6: export, erasure and retention tests cover all five tables; the Article 30 entry is in the same diff.
- [ ] Phase 6b: a hit, a crash and a timeout leave the push outcome unchanged.
- [ ] Phase 7: no token is requested when the scan, the CI check or authorize refuses; each uncarded push has a settled row that names its
      authority and one conversation line; each row of the restart table has a test.
- [ ] Phase 7: a planted secret appears in no row, log line, Sentry event or notification.

### After merge, before any workspace is switched on

- [ ] Phase 1: `approved_push` failures in 24 hours are no higher than in the 7 days before, read from Better Stack.
- [ ] Phase 6: `bash apps/web-platform/scripts/probe-publish-ops.sh` prints `publish-ops: ok`.
- [ ] Phase 6b: at least 20 recorded pushes meet its limits.
- [ ] Every item in the trial row of "Before turning it on" is recorded.
- [ ] #14893 is closed only after the trial is decided.
