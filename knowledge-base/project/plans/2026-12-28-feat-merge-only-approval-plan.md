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
blocked_by: [12668]
---

# feat(approvals): merge-only approval

## Enhancement Summary

**Deepened on:** 2026-12-29
**Reviewers:** security, database, monitoring and claims about the code (this pass); architecture (twice), TypeScript, developer experience,
simplicity, user flow, product, marketing, legal and design (before it). The CTO ruled on the security findings.

**Main changes**

1. A CI workflow that can merge by itself keeps a card for every push, and the merge card says so; Phase 0.6 measures whether GitHub blocks it.
2. The scanner's rules drop gitleaks' global allowlist, which hid real keys, and find a long key by its first lines.
3. One lock per workspace, unique indexes and a block version, so that a stop cannot be lost.
4. Migrations name the rule they drop, set lock limits, and are never rolled back over existing records.
5. Five alerts and one line per run of the expiry job, so that "nothing happened" and "broken" look different.
6. No screen promises pushes "without asking" while every push still shows a card; the Owner confirms again before the cards stop.

**Still open:** the measurements of Phase 0, and the points at the end of "Owner Decisions".

## Overview

An agent in a web conversation pushes to a branch that Soleur names and opens its pull request without a card for each step. The
workspace Owner approves the merge on a card tied to the exact pull request and commit. Public repositories, and private ones whose
CI can use secrets, get one publishing card per pull request. The feature ships switched off.

The work is one measuring task and eight pull requests. The merge card, the records and every stop control land before any code that pushes
without a card. Two parts may start now: the measuring task (Phase 0) and the broker refusals (Phase 1). Everything else waits for #12668.
The credential broker (#11637) is switched on in our own workspace just before the first live test, and one trial at the end counts the cards.
Every pull request uses `Ref #14893`. The issue closes after the trial is decided, not when the last pull request merges.

## Research Reconciliation — Spec vs. Codebase

The claims are those of the first version of the spec (2026-12-28). The current spec already contains the responses.

| Spec claim | Reality | Plan response |
|---|---|---|
| TR3, TR9: one atomic step re-checks, counts and writes the audit row | The row cannot know the outcome before the push, and the scan needs the private copy made inside `pushApproved` | Two steps: authorize before the token, settle after the push |
| TR2: fast-forward from the last commit | The push has no lease, and a lease alone accepted a non-fast-forward (measured by the CTO) | Lease on GitHub's live tip plus an ancestry check in the private copy |
| TR2: one branch per conversation, insert-once | A second task or an undo in the same conversation would have no branch | One active server-named branch per pull request |
| TR4: scan all new commits | Workspaces are cloned with `--depth 1`; the copy ends at a boundary the agent can edit; nothing records what GitHub already has | Exclude only commits GitHub confirms; refuse a commit whose parent is neither new nor excluded |
| TR4: a server-side scan | No scanner in the image. Run directly on repository files, gitleaks skips some files and reads the repository's own config | A pinned binary on files the server prepares, with a canary in each |
| TR4, TR5: these checks can ask for a card | They run in the push handler, after the gate has decided; a handler cannot return to the gate | A stored note per commit makes the repeated call raise the card |
| TR5: workflow changes need a card | The live `soleur-ai` App has no `workflows` permission, so GitHub probably refuses them even with a card | Measure in Phase 0; never offer a card that cannot work |
| TR8: use limited tokens | `mintScopedInstallationToken` refuses private repositories that have forks or allow forking | Use `generateInstallationToken` with `permissions` and `repositories`, for the new calls only |
| FR3: the agent opens a pull request | `create_pull_request` is not registered in Concierge conversations and never checks a grant | Phase 2 adds a separate web tool with a grant check and a card first |
| FR4: check results for the commit | The App cannot read commit statuses | Gate on GitHub's merge state; measure in Phase 0 whether that state sees them |
| "Nothing reaches the default branch without a card" | `edit_c4_diagram` and knowledge-base sync write there today, without a card or a scan | The diagram tool is off while the setting is on; the sync is a stated exception; a scan before customers (#14926) |
| Acceptance: existing tests pass unchanged | The execution grant gains a required `origin` | "Existing behaviour is unchanged"; fixtures may gain the field |

## Research Insights

Paths are under `apps/web-platform/` unless they start with another root. Facts were read from `origin/main` at `e5080b8c91` on
2026-12-28 and checked again at `a6ea3cc17c` on 2026-12-29. "Web conversation" means one that runs through `server/cc-dispatcher.ts`.

**Premise validation.** #14893 and its blocker #12668 are open; #12668 has no closing pull request. `approval-queue` is on for
every production workspace and `credential-broker` is off everywhere (live flag read, 2026-12-28). Since then #14898 and #14860 merged; they
change 15 lines of `classify.ts` and `vend-agent-text.ts` and nothing in `server/approval/`, `push-branch.ts` or the migrations (checked
2026-12-29). #14908 (for #14892) is an open draft that also edits `vend-agent-text.ts`; #14883 edits ADR-325. The newest migration on main is
213 and the newest ADR is 359. Open pull requests use ADR 355, 356 and 358, and the broker session may take migration 214, so all new numbers are
provisional.

**Property List.**

- P1: in an eligible session, a push to the conversation's own branch needs no card.
- P2: in a web conversation with the setting on, the agent changes the default branch only through a merge the Owner approved.
- P3: no known secret format leaves in an uncarded push. Knowledge-base sync is a stated exception.
- P4: an uncarded push cannot start a GitHub workflow that can use secrets unless the Owner approved that workflow. For other services, the
  Owner is warned when turning this on.
- P5: the Owner sees each uncarded push and can stop the next one.
- P6: every uncarded push can be accounted for later without storing its content.
- P7: with the feature off, behaviour is what it is today.

**Cut List.**

- Broker allow path without a card: buys P1; the platform push tool already pushes a pinned commit from a private copy.
- Reusable approval row: buys P1; breaks ADR-309 invariant 2.
- New scheduled job for overdue grants and old audit rows: buys P6; `server/inngest/functions/cron-approval-expiry.ts` already runs on
  a schedule with a monitor. Expiry itself is checked at each use, never by the job.
- New notification kinds: buys P5; `ApprovalNotifyKind` `requested` already carries content-free text for any card.
- A phase that only records: buys a false-alarm rate; a replay over past merges gives a better one without pushing.
- A cap on pushes per approval, a list of GitHub environments, a wider search for known values: no named harm, or no measured gain.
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
- `create_pull_request` is not registered in web conversations. Only `github_push_branch` is (`server/cc-github-push.ts`). Older conversations
  without an active workflow still run `server/agent-runner.ts`, which registers both; they keep today's cards.
- The broker posture is computed in `server/cc-dispatcher.ts` (`resolveBrokerPosture`, `server/credential-broker/b1-seam.ts`) in the
  same closure as the push tool's registration, but is not passed to it.

**What does not exist on the server.** A merge tool (one cron merges, `server/inngest/functions/_cron-safe-commit.ts`), a read of
commit statuses, a read of rulesets or a merge queue for a connected repository (`server/inngest/functions/cron-bot-pr-reaper.ts` reads the
queue rule of our own repository only), a workflow list, a secret scanner in the image, a server-named branch, and a
grant record. The customer App manifest and the live `soleur-ai` App (read 2026-12-28) have no `statuses` and no `workflows`
permission.

**Registrations a new gated tool or table must join.** ADR-309 § "Adding a gated tool" is the checklist for tools; the
`approval_request.tool_name` CHECK needs a migration. **Do not copy 189:** since 198 two rules name `tool_name`, so its loop would abort the
release, or drop the credential hash rule if the count were relaxed. Drop `approval_request_tool_name_check` by name. A table with a user id joins: `server/dsar-export-allowlist.ts`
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

**Related.** #12668, #11637, #13618, #14892, #14896, #9601, #12663, #14926, #14927, #14928, #14934, #14935; pull requests #14895 (this one), #14898 and
#14908. The broker's switch-on list is [a comment on #11637](https://github.com/jikig-ai/soleur/issues/11637#issuecomment-8182372073), edited in place.

**Open questions (Phase 0 answers them):** whether GitHub's merge state reflects commit statuses the App may not read; which App
permission GraphQL `mergeQueue` needs; the answer to a merge call on a queue branch; whether an App without `workflows` is refused when
a merge brings in a workflow file; whether push protection covers App pushes; which GitHub plan branch rules need on a private repository.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react`
- `soleur:ai-elements`: Load skill soleur:ai-elements before writing any chat or agent UI. First task of Phases 3 and 7.

## Proposed Solution

### One push without a card, step by step

1. **Gate.** `runApprovalGate` (`server/approval/gate-flow.ts`), after canonicalization and before `reserveSlot`, asks an optional
   `publish` dependency for a decision. Only `server/cc-dispatcher.ts` supplies it, and only when the broker posture is `admitted` and both
   flags are on. Every decision has a closed reason; an error or a timeout means today's card and a Sentry event. The handler never relies on
   the gate for a stop or pause: it reads the block itself (see "What restarts pushing").
2. **Branch.** Soleur names one branch for each pull request, with a random suffix and no conversation id. If the agent names another
   branch while none is open, the tool answers once with Soleur's name. If the agent insists on its own name, today's card. A name is
   never rewritten silently.
3. **Grant.** `putPublishGrant` stores `origin: "publish"`, the commit, the branch and the row id, for 120 s. It accepts only the push and
   pull request tools. After a consumed publishing approval the gate also calls `putPublishGrant`, never `putGrant`, live and late.
4. **One read from GitHub** with a read-only token for this repository: the branch's tip, the default branch, the repository's current
   name and numeric id (which must equal the id on the branch's row), and every open or finished pull request from this branch. The tip is read once and used for the scan, the ancestry check, the
   row and the lease. Unreadable: refuse. Renamed repository: today's card. An open pull request with auto-merge armed: refuse, and say
   where to turn it off. A merged or closed pull request, or a branch that disappeared after our push, ends the row; the agent gets the
   next name and is told to start from the fresh default branch.
5. **Copy, ancestry, base, scan, CI check** inside `pushApproved` (`server/push-branch.ts`). In the copy, the tip must be an ancestor of the
   commit. If not, refuse and tell the agent to fetch, merge the branch and push again. This covers "Update branch" and edits made on GitHub.
   If the name exists on GitHub before our first push and no crashed push of ours explains it, choose a new name.
   Refuse a head commit with a marker that skips CI (`[skip ci]` and its variants, `skip-checks: true`), and any commit that contains
   `Soleur-Approval:`.
6. **Limits.** The process-wide place is freed when the copy is sealed, as today. At most 2 scans run per process; 60 s for the scanner,
   120 s from sealing to authorize; past a limit, today's card.
7. **Repository check**, as today, and **visibility**, read from GitHub now. Anything but a clear "private" needs a publishing card that
   shows it.
8. **Authorize.** `authorize_uncarded_push` re-checks Owner, setting, text version, grant, visibility, stop and pause, that the workspace
   has one member and the requester is an Owner, and inserts the event row as `started`.
9. **Token**, limited to this repository by its id (`repository_ids`) and to `contents: write`. No token with a write permission is requested before this step.
10. **Push** with `--force-with-lease=refs/heads/<branch>:<tip>`, empty on the first push.
11. **Settle** on every exit after authorize: `pushed`, `not_pushed`, `rejected` or `unknown`. One transaction updates the event only while
    its outcome is still `started`, writes the conversation line once per event, and for `pushed` stores the commit on the branch's row.

The expiry job settles rows still `started` after 15 minutes, as separate steps with their own limit and counters, so that they cannot
turn the approval monitor red:

| Finding | Outcome |
|---|---|
| The commit is in the branch, or in the pull request's head | `pushed` |
| The branch exists without the commit | `not_pushed` |
| Branch gone and pull request unknown, conversation deleted (pushes only, which need the branch name), or unreadable for 24 hours | `unknown`, final; only "unreadable" alerts |
| A merge, also when the conversation is gone | The pull request's merged state on GitHub |
| Opening a pull request | A pull request from this branch exists, or not |

If the first push of a branch was cut off and the tip equals that event's own commit, the next push settles it and goes on. If the tip is
another commit: today's card.

### Opening the pull request

Same state check, then the scan of title and body, the CI check, authorize, the call, settle. Where a card is shown, title and body are
scanned before the card is stored, in `resolveServerDerived`; otherwise a secret would already sit in `canonical_action`. Stop and pause refuse it. A secret in the
text opens nothing and pauses nothing; the agent may reword. If one is already open from this branch, its number and link are returned
and stored. The base must be the repository's default branch.

### When a check finds a reason for a card

The gate has already decided when these checks run. The handler then pushes nothing and stores a note beside the execution grants, keyed
by commit: `todays_card` or `publishing_card`, closed reasons, and the workflows to name. "A card is needed" is a normal result, not an
error, and tells the agent to repeat the call once.

- A note can only make the gate ask. It can never skip a card, and only a note raises a publishing card, so the Owner is asked after a
  clean scan.
- The publishing card binds repository, visibility, workflows and the id of the branch's row, not the commit. A repeat after a late
  approval matches; an approval for one pull request cannot open the next.
- An approved "unknown" covers the same unknown. Soleur asks again only when it learns something wider.
- A lost note costs one more round of checks. The checks always run again before a push.
- **Public or unknown visibility:** a check that could not finish refuses the push, because unscanned content must not go public. The message
  names the way out: split a large push; the user adds an unreadable file on GitHub, on this branch; fetch the default branch; try again
  after a timeout. Where this plan says "today's card" for an unfinished check, it means private repositories.
- If today's card is needed for a push anyway, it also carries the warnings of the publishing card (public repository, workflows with
  secrets), and no publishing card is raised. Only a stop or a pause still needs the publishing card.
- One round collects every reason, so a scan limit plus a workflow change gives one card. A new reason gives a new card that names all.
- The execution grant has a closed `origin`: `publish`, `card` or `card_after_note`. The reasons are part of the approval itself: the push
  spec gains an optional closed list `card_reasons`, filled from the note; without it today's hash does not change. The card waives
  "could not finish" and "a workflow can merge", never the check: the scan runs again, and a hit still stops the push, also one found before a limit. A lost note
  leads to the same note and the approved card still matches. Without this, a push that needs today's card would ask forever.

### What restarts pushing

The first matching row wins.

| Situation | Result |
|---|---|
| Flag off, or setting turned off | Today's cards; the card names a secret found earlier |
| Stop or pause, and a second member or the Owner who turned it on lost the role | Refuse. A current Owner is told: turn the setting off, or restore the condition |
| A second member or that Owner lost the role, no stop or pause | Today's cards |
| Requester removed, or repository changed | New conversation |
| Public or unknown visibility, CI that can use secrets, a stop, a pause after a secret, or 7 days passed | Checks only, then a note, then one publishing card that names every active reason. Approval clears them all |

**A stop or pause cannot be passed.** While the setting is on, the push and the pull request handlers read the block themselves, for every
origin of the grant and every branch, from the conversation's latest row, ended or not. Open branches are looked up by workspace and
repository, so another conversation cannot push unscanned work to one, by the push tool or the broker. Unreadable means refuse, and with the flag on so does an unreadable setting. A pause survives turning the
setting off and on again. The broker's Phase 7 refusals (open branch, pause) also apply only while the setting is on; those of Phase 1 always apply.

An ended grant is not a reason by itself: a private repository that needed no card gets a new branch and no card. A stop or pause that was
not cleared moves to the next branch. The rules are one typed table that code and tests share.

Stop, a pause and turning the setting off end every pending or approved publishing request in the same transaction (`expired`, and its inbox item
becomes information only), and consuming refuses a request that does not name the current block version. A denied card is final until the user asks again. While stopped or paused only the publishing card is
offered. If the content cannot be checked, the push is refused with the limit and the next step: remove the named file, fetch the default
branch or split the push. Only the Owner is told that a new conversation is the last way out, with a warning after a secret, because a pause does
not carry over; the agent never gets it as an instruction.

### What is scanned

- Base: GitHub's default-branch head if the copy has it; otherwise the workspace's `refs/remotes/origin/<default>`, read as data, and
  used only if it is exactly 40 hex characters and `GET /compare/<default>...<sha>`, with the branch name URL-encoded, answers `behind` or `identical` with `ahead_by` 0. Otherwise: today's card.
- Every object of `rev-list --objects <sha> --not <base> <tip>`, commit objects included, plus the names in new tree objects. Never a
  diff, and never the scanner's `git` mode, which misses content added inside a merge.
- A value is not new if the old version of the same path in the base holds it and the same rule flags it there, in the same run. A hit
  in a file name, a commit message or pull request text has no old version.
- Limits, all starting values: 20 MiB of new content, 20,000 objects, 1,000 commits. Over a limit, or an archive or compressed file:
  today's card, not a hit. That card says that the check could not finish.

### After a hit

No write token is requested and the conversation is paused, for its other branches too. A push to the open branch then runs the checks
only. A card never overrides a hit. For a false alarm the Owner, not the agent, is told the way out: turning the setting off, which applies
to the whole workspace and also ends the checking. The message names a category and, within spec TR4, the file, but no line number,
excerpt, length or hash.

If GitHub's own push protection blocks the push, that is a hit too (`push_protection`). Its way out is on GitHub, not in the setting.

### Merge

`github_merge_pull_request` is registered in web conversations only when the posture is `admitted`, always asks, and works only in a
one-member workspace. Before the card (in `resolveServerDerived`, so an approval is not spent on a refusal) and again just before the
call, one GraphQL read returns head, base, draft, state, auto-merge, `reviewDecision` and `mergeStateStatus`. Anything but `CLEAN`, a
failing or pending check run, a queue, or an unknown answer refuses with a typed `MergeStateError` and its own message:

| State | What the person is told, always with a link and "nothing was merged" |
|---|---|
| Checks running or failing | Which; ask again when they finish, or ask for a fix |
| `REVIEW_REQUIRED` | GitHub needs their review; finish it there. Soleur never submits a review |
| `CHANGES_REQUESTED`, or `BLOCKED` for another reason | GitHub is blocking the merge; no invented reason |
| Conflict, or behind the base | Ask the agent to bring the branch up to date |
| Draft, or auto-merge armed | What to change on GitHub |
| Merge queue | Merge it on GitHub |
| GitHub does not force a pull request on the target branch, force pushes or deletion are allowed there, the App may bypass the rules, or "Allow auto-merge" is on (`rules_missing`) | What to change on GitHub, all points in one message, or that the GitHub plan does not offer it; merge it there |
| These rules cannot be read (`rules_unreadable`) | Soleur cannot read them; merge it on GitHub. Also reported to Sentry, because a change at GitHub would look like this |
| Permission missing | Accept the permission |
| `UNKNOWN` | One more read after 10 s, then ask again shortly |
| No check runs, 120 s after the branch's last settled push or the pull request's last update | A card that says "Soleur found no automatic tests for this version". If either tree has a file in `.github/workflows/`: "This repository has automatic workflows, but none ran for this version." A skip marker in the head commit is named |

The server writes the whole merge title and message, squash included, from fixed text, the pull request number and the approval id; nothing
in it comes from the agent. The approval binds repository (its GitHub id), pull request, head, base (name and commit), method, card text version and what the card showed about checks
(`passed` or `none found`). The rebase method is refused, because it leaves no merge commit; the execution binding carries the approval id and the
approved base. The approval stores the hash of the card that was shown (`shown_action_sha256`). Today the database refuses
it on any row that is not a credential row, so migration 217 changes the guard trigger, `decide_approval` and the hash rule, and the chat
card and the approval page send it. The merge
commit gets a line `Soleur-Approval: <approval id>`, without a name or email; the database row is the evidence, not the line. If the base
moved after the approval, Soleur asks again, because the merged result may differ from what was tested. The card also says when commits
carry another person's name and, from Phase 7, when the pull request was opened elsewhere. The call is GitHub's synchronous REST merge with `sha`. A 405 or 409 is final. After a timeout or a 5xx the tool never merges
again: it reads the pull request once after 10 s and says "Merged" or "Soleur can't tell yet"; the expiry job settles it. A late approval
works as today: nothing merges until the agent is asked again.

**CI can still merge.** A workflow that holds a write token can merge or push without Soleur. The merge card is not withheld for that, because merging on
GitHub leaves the same route open; from Phase 7 the card says that a workflow in this repository can also merge without it. A GitHub rule that blocks
the Actions token (a required check that only Soleur's App may set) needs `statuses: write` and is separate work for partners (#14935).

### Writes to the default branch that this feature does not gate

"In a web conversation with the setting on, the agent changes the default branch only through a merge the Owner approved." To keep that
true and honest:

| Path | Disposition |
|---|---|
| `edit_c4_diagram` | Not registered while the setting is on; its handler refuses too. The agent can still change diagrams on its branch |
| Knowledge-base sync | Stated exception: older conversations and the first sync after connecting. Limited to `knowledge-base/`. Not scanned |
| Saves, uploads and undo in the app | The signed-in person's own click |
| Background agent, workflow start, cron jobs | Own grant, own approval, or our own repository |

A test lists every GitHub write site with its disposition and turns red on a new one. Both unscanned paths need a scan before any customer (#14926).

### Data

| Table | Holds | Notes |
|---|---|---|
| `workspace_publish_setting` | one row per time an Owner turns the setting on: who, when, the version of the text they agreed to, who ended it and why | off with more than one member. Text 1 (Phase 7) says that Soleur still asks before each push; text 2 (Phase 8) says that it does not. A card is skipped only with text 2, so the Owner confirms again; with text 1 the checks go on and every push keeps its card |
| `conversation_publish` | one row per branch and pull request: repository and its GitHub id, branch, last pushed commit, pull request number, stop and pause as separate fields, a block version, grant (approval id, end date, approved visibility, and a hash of each approved workflow with its triggers and reasons), end | at most one open row per conversation; deleted with it; the only place the branch name is stored. A stop or a hit before the first push creates the row, with a name that Soleur chooses |
| `agent_publish_event` | workspace, conversation, row id, requester, authority kind and approval id, visibility and card text version at approval, repository and its GitHub id, action, commits, pull request number, scan verdict and version, stage and closed reason, outcome, times | push, pull request, merge, grant opened and ended, stop, pause, refusal and fallback to a card; for a merge also the approver, merge commit and check state as shown; no branch name, text, title, path or matched value |

Clients have no table access; Owners read through functions. In events, `conversation_id`, the row id, the approval id and the setting id have
no foreign key. No foreign key to a user or workspace uses RESTRICT or NO ACTION, which is the default. Stage and reason are
closed lists checked by the database. With the flag or the setting off, no push row is written. If a row cannot be written, the push or
merge does not run. Consuming the approval copies the approved workflows into the row, because `canonical_action` is cleared 30 days later.

**Rules for the functions and migrations:**

- **One lock.** Every function that authorizes, stops, pauses, turns the setting on or off, consumes a publishing approval, settles, or opens
  or ends a branch row first takes one advisory transaction lock per workspace, before any row lock (precedent:
  `upsert_opencode_offboarding_state`, migration 213). Without it a stop can be overwritten, or lose a deadlock.
- **Unique indexes:** `(workspace_id) WHERE ended_at IS NULL` on the setting and `(conversation_id) WHERE ended_at IS NULL` on the branch rows.
  Accepting text 2 ends the text 1 row and every open publishing grant and request in the same transaction.
- **A block cannot be lost.** Stop and pause insert a row if none exists, and raise if they changed nothing. "Latest" is decided by an identity
  column, because `now()` is equal for rows written in one transaction. The publishing approval binds the block version, and
  consuming refuses another version.
- **Settling.** Lock the conversation row `FOR KEY SHARE`; if it is gone, settle without a line and without the branch update. Only the newest
  `pushed` event of a branch updates its last commit. Phase 4's function (218) settles merges only; 220 replaces it with the same
  signature, and the down file of 220 restores the first version.
- **Write-once applies to `agent_publish_event` only**, by a trigger with five exceptions: settling; erasure, which also clears `repository`;
  a user id set to null by the deletion of the account; a workspace that is already gone; retention by age. A trigger that raises on
  the branch rows would block deleting a conversation. Precedent: `approval_request_guard`, migration 180.
- **Permissions.** Turning the setting on is for `service_role` only, called by the route with the verified user id, and checks Owner and
  member count again. Functions that users call check `is_jti_denied_from_jwt()`. `create_approval_request` and `consume_approval` refuse the
  publishing name, as 198 does for credentials. A restrictive insert policy on `messages` keeps members from writing the new line kind.
- **Limits.** `SET LOCAL lock_timeout = '5s'` at the top of 217 to 221, because foreign keys briefly block writes to `users`, `workspaces`
  and `conversations`; 221 also sets its own `statement_timeout`.
- **Rollback in production is both flags off, with the tables kept.** The down files of 217 to 220 refuse while their rows exist, because
  dropping the tables would destroy the records and break account deletion. `DROP TABLE` comes last.

```mermaid
erDiagram
  workspace_publish_setting ||--o{ agent_publish_event : "authorises"
  conversation_publish ||--o{ agent_publish_event : "is recorded in"
  approval_request ||--o| conversation_publish : "opens the grant of"
  approval_request ||--o{ agent_publish_event : "authorises"
```

## Implementation Phases

Each phase after 0 is one pull request from a fresh main: eight in all. Tests come first in every phase.

> **Amended 2026-12-31, check before Phase 2.** Migrations 214 to 216 were taken on main, so this feature's five move from 214 to 218 to
> 217 to 221. Open branches also use 218 and up: check again before Phases 3, 4, 6 and 7. ADR 360 is still free. Phase 2 found that the
> pull request call can use the `scope` and scrubbed form of `githubApiPost`, so `createPullRequest` stays unchanged. Phase 0 is not done;
> Phases 3, 5, 7 and 8 need its measurements.

> **Amended 2027-01-01, Phase 0 done.** Record: `knowledge-base/project/specs/feat-merge-only-approval/phase-0-measurements.md`. Results that
> bind later phases:
>
> - **3:** the merge state is the gate, no App change. A branch with a queue still reads `CLEAN`, so the queue is always read by GraphQL. Classic
>   protection needs its own token with `administration: read` (the merge token gets 403; 404 means "no classic protection").
>   "Allow auto-merge" is read by GraphQL `autoMergeAllowed` with a read token, so the extra write token is dropped. When the failing check is a
>   commit status, its name cannot be read, so the message does not name it.
> - **5:** the "can merge" class stays, for `contents: write` and `actions: write`; `pull-requests: write` is not added. The default Actions
>   permission needs `administration: read`.
> - **7:** GitHub refuses a push that changes a workflow: refuse before any card. A branch that merged workflow changes from the default branch is
>   accepted. A merge of a pull request with a workflow change is **not** refused by GitHub.
> - **8:** the `statuses: read` condition does not apply.
>
> The ADR is now 361: another open branch uses 360. That branch also uses migrations 218 to 229.

**Before each phase**, re-check on a fresh main: the files, helpers and symbols this plan names; the migration, ADR and Article 30 numbers;
the push and gate behaviour, which #12668 may change; the Phase 0 measurements if they are over 60 days old (Phases 3 and 8); the scanner
version (5 and 7); card texts and wireframes (3 and 7); the CLO's conditions (4, 6 and 7). If one fails, amend the plan first.

### Phase 0: Measure, and record the decision (can start now)

- 0.1 In a throwaway private repository: one failing commit status and no check run. Read `mergeStateStatus` without and with
  `statuses`, then with the App that customer sessions use. Repeat for a pull request that waits for a required review.

  | Result without the permission | Decision |
  |---|---|
  | `UNSTABLE` | The merge state is the gate. No App change. |
  | `CLEAN`, `UNKNOWN` or an error | Add `statuses: read` to the App after a CLO check. An installation that has not accepted it gets no merge card and keeps today's cards, and is told why. Phase 8 checks this before it skips a card. |

- 0.2 Read GraphQL `mergeQueue(branch)` and `isMergeQueueEnabled` with an App token on a repository whose queue uses classic protection. If
  neither shows the queue, use the REST rules alone and treat a 405 as "merge this on GitHub". Read the branch rules, the bypass
  list and the auto-merge setting with the customer App and the exact token that the merge tool would use:

  | Result | Decision |
  |---|---|
  | Classic protection is readable with `administration: read` | Use it |
  | For rulesets, the rules are readable and GitHub answers `current_user_can_bypass: never` to an App token | Use that; any other answer, `pull_requests_only` or a missing field included, counts as unreadable |
  | Rulesets cannot be judged | The card works with classic protection only. No new App permission in this feature |
  | "Allow auto-merge" needs `contents: write` | A token for that read only, limited to the repository and kept on the server |

  Each rule is judged alone: required pull request, no force push and no deletion must each come from classic protection without a bypass for
  the App, or from an active ruleset that answers `never`. Repeat the test with the App of the trial workspace; `soleur-ai` has
  `administration: write`, so it does not meet the CLO's "no admin rights".

- 0.3 Push a workflow change with an App token; merge a pull request that contains one; push a branch that merged workflow changes from
  the default branch. Record all three answers.
- 0.4 In a public throwaway repository: push a made-up secret with an App token and record how push protection answers. If it does not
  block, record that and use the text in our learnings ("GH013: Push cannot contain secrets").
- 0.5 Write the new ADR as `proposed`, with the measurements (last).
- 0.6 Can a workflow merge by itself? In the private throwaway repository, under the partner's GitHub rules (pull request required, no
  required approval; a result of yes for (2) adds that right to the "can merge" class): (1) a pull request job with `contents: write` merges its own pull request; (2) the same with only
  `pull-requests: write`; (3) the job pushes to the default branch; (4) a job with `actions: write` starts another workflow; (5) the customer
  App reads the default token permission. If GitHub blocks 1, 3 and 4, the "can merge" class of Phase 5 is dropped.

### Phase 1: Broker refusals (may go before #12668, by the Owner's decision)

- `server/credential-broker/classify.ts` refuses, card or not: `main`, `master`, refs outside `refs/heads/`, deletes, more than one
  update, every push option.
- The classifier runs in the separate hook process, so the default branch crosses the admission handshake: read in `cc-dispatcher.ts`, carried
  through `b1-seam.ts`, `intercept-contract.ts`, `intercept.ts` and `server/egress-chain/protocol.ts`. `session-scope.ts` stays pure and
  import-free.
- Closed reasons: `default-branch`, `ref-outside-heads`, `delete` and `default-branch-unknown`, next to today's `too-many-updates` and
  `push-option`. Only `default-branch-unknown` emails the operator, because it stops every push of the session.
- The session's scope carries the default branch, read once at admission. The classifier refuses it, and refuses every push when it is
  unknown. The fallback to `"main"` in `server/agent-runner.ts` is not used here.

### Phase 2: Pull request tool in web conversations (flag `merge-tool`, off)

- A separate builder for web conversations. The one that `server/agent-runner.ts` uses, and the shared spec in
  `server/approval/canonical.ts`, stay as they are.
- `base` is required and must equal the stored default branch, so the gate and the handler compute the same key. A wrong or missing base is
  refused in `resolveServerDerived`, for the web runner only, before a card is shown. The tool checks its
  grant, returns an open pull request from the same branch, and shows today's card.
- `gitWithInstallationAuth` and the sealed push gain an optional `scope` (repository and permissions). Only the new, flagged calls pass
  it. Class `http_422` gets its own text.
- **No branch name in logs.** Today `createPullRequest` logs GitHub's answer, `githubApiGet` and its retries log the address, and Sentry records
  every outgoing address. All new calls use closed error classes and the scrubbed form, `createPullRequest` gets a scrubbed mode, and
  `scrubSentryBreadcrumb` keeps method, status and route shape of an `api.github.com` address and masks the names after
  `/repos/{owner}/{repo}/`. Git's own error text never reaches the agent from a new call.
- While the flag is on, one line says whether the tools were registered, with a closed reason, like `cc-push-registration`.
- The broker notice and its test stay as they are. The prompt names the tool only when it is registered.

### Phase 3: Merge tool and merge card (flag `merge-tool`, off)

- `server/github-merge-state.ts` (merge state, review state, check runs, queue) and `server/github-merge.ts` (the call and the re-read).
- `github_merge_pull_request` follows ADR-309 § "Adding a gated tool", all seven steps. `ExecutionBinding` gains the approval id and the
  approved base, on both allow paths.
- Cards and messages follow frames 01 and 02. Change flags (sign-in, payments, data, dependencies, deployment) come from file paths, with
  "it can miss something". Labels use a lighter grey than the app's `#6a6a6a`, which is too faint (3.3 to 3.7:1); the existing card keeps
  its look.
- The check of the GitHub rules, the approval line in the merge commit and the stored card hash: the first partner's approval rests on them.
- `gate-flow.ts` handles `MergeStateError` before its generic branch, so that "checks still running" is not reported as a fault. Outcome
  lines and alerts come with Phase 4; the flag stays off until then.
- If GitHub cuts the list of changed files short, the card says so.
- The census of GitHub write sites, extending `test/census-git-push-sites.test.ts`.
- The CLO's ruling on condition C3 as a dated file in `knowledge-base/legal/audits/`.

### Phase 4: Event record

- `agent_publish_event`, its functions, `LAWFUL_BASIS` and `RETENTION` notes. Functions revoke `anon` and `authenticated` by name.
- Retention in `cron-approval-expiry.ts`, at most once a day: 36 months, and 12 months for fallbacks to a card.
- Migration 218 holds every stage and reason that later phases need, or 219 and 220 widen the lists.
- Data export with `SELECT` for `service_role` in the same migration. Erasure as for `approval_request`: ids cleared, or all rows deleted
  for a personal workspace with no member left. It runs after `anonymise_workspace_members`; a failure aborts the deletion. A repository
  owner name that is the erased person's login is cleared; name the source of that login first, because `users.github_username` may be empty. A row missing at settle ends quietly.
- The merge tool writes its event from here on. `merge-tool` is not turned on for anyone before this phase is merged.
- Alerts, probe and runbook: see Observability. Legal records of the same pull request: see GDPR.

### Phase 5: Scanner and CI check (nothing calls them)

- gitleaks 8.30.1 as a verified stage in `Dockerfile`, copied to `/app/bin/gitleaks`, root-owned.
- `server/push-new-objects.ts` (base and object list) and `server/push-secret-scan.ts` (prepare, run, judge, compare with the old version),
  behind one small interface: files in, findings out.
- Objects are written under neutral names in 64 KiB windows with 8 KiB overlap, behind a fixed text line and before a per-run canary built
  at run time. A blob with NUL bytes also gets a copy without them.
- Runs in `dir` mode in bubblewrap without network, 512 MiB, 60 s, with the server's config, `--ignore-gitleaks-allow`, a missing
  ignore file and `--exit-code 42`. Clean means: exit 42, a valid report, every canary found, nothing else.
- The report is not redacted, because the comparison needs the value. It stays in the private run directory, is compared in memory and is
  deleted with the run. The scanner's output is never logged.
- `server/push-secret-scan.toml` is a copy of the 8.30.1 default rules with their own exceptions, **without the global allowlist**, plus Soleur's
  own rules. The global list hides real keys: any match that contains `false`, or the alphabet, is reported clean (measured; our CI scan has
  the same gap, #14934). One extra rule flags a BEGIN line followed within 400 characters by 40 key characters, so a key longer than the
  overlap is found without its END line. The file records the version and hash of its source, compared at each upgrade.
  Replay over the same 400 merges: 24 flagged with the default rules, 25 (6.3%) with this file.
- A test compares it with `.gitleaks.toml`: every custom rule is
  present or listed with a reason; path exceptions are never copied. One made-up secret per promised format runs against the built image.
  The CTO owns the rules, reviews them every 90 days and at each release; the config holds the date and a test in CI fails after 120 days.
- `server/push-ci-exposure.ts` reads the pushed tree and the default branch, for workflows that a branch, a pull request or `workflow_run` can
  start. Three results, the first match wins:

  | Class | Match | Result |
  |---|---|---|
  | Can merge | effective `contents: write` or `actions: write`. Without a `permissions` block, the repository's default counts (`GET /repos/{owner}/{repo}/actions/permissions/workflow`); unreadable counts as write | Today's card for each push, with the reason and the fix (`permissions: contents: read`) |
  | Can use a secret | a secret, identity token, other write token, self-hosted runner, `environment:`, a reusable workflow, or a file it cannot read | Publishing card that names the workflow |
  | Other service | a known config file in the root of either tree (`.circleci`, `vercel.json`, `netlify.toml` and similar) | Publishing card that names the file |

  Measured by the CTO on 200 active public repositories, by static reading that counts too many: 14% have explicit `contents: write`, 24% have
  no `permissions` block, 8% have such a config file. Check suites of other Apps prove nothing (130 of 200, only 7 with real runs) and are not used.
- **One CI job** in `ci.yml`, part of the required `test` result, runs the scanner tests in the built runtime image; `ci.yml` builds only
  the `builder` and `cli-tools` stages today. The runtime stage needs the build context `egress-injector`; copy the fetch
  (`infra/fetch-iron-proxy-binary.sh`) and the build arguments from `.github/workflows/egress-chain-measure.yml`. The job always starts and decides in a step: it builds when the image, the lock file, the scanner,
  the push code, `server/publish/` or the job itself changes, or when the changed files cannot be read. It fails if a test is skipped or
  bubblewrap cannot run. No condition on the job itself, because a skipped required check stalls the queue. Measure the build time without
  the registry cache first.
- **Replay** over at least 300 past merges of our own repositories, the trial repository included: hits per rule, limits reached, time.
  Only counts are kept. Each flagged value is sorted into real or false on the machine that ran it. A real one is replaced the same day.

### Phase 6: Setting and Stop (flag `uncarded-push`, off; both controls hidden)

- `workspace_publish_setting` and `conversation_publish`, their functions, export, erasure and retention (settings: 36 months after they end).
- Workspace setting with a confirmation (frame 07). Before the Owner confirms, it says whether this repository can get a merge card and, if
  not, whether a GitHub setting or the GitHub plan is the reason (five cases, texts in `texts.md`). Pushing without a card still works there, and merging happens on GitHub. It cannot be turned on with more than one member, and counts as on only while the
  Owner who turned it on is still an Owner; the page says why if not. Turning it off is the workspace stop. The row is absent while the
  flag is off, and the server refuses to turn it on before Phase 7.
- Stop for the conversation: the bar of frame 05, hidden while the flag is off. `edit_c4_diagram` is off while the setting is on.

### Phase 7: The real order, still with a card

- While every push still shows a card, the setting is called "Check agent pushes before they go out", and no screen promises pushes without
  asking (Phase 7 texts in `texts.md`).
- With the setting on, a push to the open branch still shows today's card. The handler then runs every step above. A hit really stops it.
- Server-named branches, the notes, the publishing card (frames 03 and 04) as its own canonical action under a name that is not a tool, the
  "push stopped" message (frame 06), the conversation line (frame 05), and one transaction for settling and the line.
- Any approved push to the open branch records its commit, so that a carded first push does not card the next ones.
- The broker refuses a push to the open branch and names the push tool instead. While the conversation is paused it refuses every push and
  pull request. Both checks sit in the dispatcher's answers in `channel-deps.ts`: in `createVend`, before a card, and in `consume`, which
  loads the approval by id to learn its ref and kind, within the existing 3 s and before the spend, so that a refusal spends nothing.
  Unreadable means refuse. Closed reasons: `open-branch` and `paused`, which email nobody, and `block-unreadable`, which does. Accepted: a pause that lands between that read and the spend.
- A file under `.github/workflows` counts as changed only if it differs from the base and from the tip. If Phase 0.3 shows that GitHub
  refuses such pushes: refuse before any card, tell the agent to push the rest, and give the user the change to make on GitHub. Otherwise,
  and always for `.github/actions`, today's card.
- The CI job of Phase 5 also runs the integration test.
- One integration test with a real Postgres, a real git remote and the scanner from the built image, including a process killed after the
  push.
- **Live test** in the trial workspace, on the production deployment, with the broker on (its token needs the customer App, which dev does
  not have, and each switch step needs the Owner's go): at least 10 pushes, all settled; one planted secret stopped; one killed push
  settled by the job; one publishing card approved; one pull request merged by the merge card.

### Phase 8: Without a card

- The gate may skip the card for a decision that Phase 7 already makes. Failure texts depend on the grant's origin.
- The setting page offers text 2, and nothing is preselected. It says that a repository where a workflow can merge keeps a card for every push. Until an Owner confirms it, the checks go on and every push
  keeps its card. Confirming ends every pending or approved "Allow pushes" request and every open grant in one transaction, because they were
  given while Soleur said that it still asks.
- If Phase 0.1 led to `statuses: read`, an installation that has not accepted it keeps today's cards.
- `PUSH_DISCLOSURE` (`lib/web-egress-disclosure.ts`) becomes conditional in the same pull request.
- A small change, reviewed for security alone. Not turned on before Phase 7's live test has passed.

## Files to Create

Paths are under `apps/web-platform/` unless they start with another root. Migration and ADR numbers are provisional; the broker session may
take 217 first.

| Phase | Files |
|---|---|
| 0 | `knowledge-base/engineering/architecture/decisions/ADR-361-uncarded-publishing-to-a-server-named-branch.md` |
| 2 | `server/web-pull-request-tool.ts`, `test/web-pull-request-tool.test.ts` |
| 3 | the CLO's ruling on C3 in `knowledge-base/legal/audits/`, `server/github-merge-state.ts`, `server/github-merge.ts`, `components/chat/merge-approval-card.tsx`, `supabase/migrations/217_approval_request_merge.sql` (also the guard trigger, `decide_approval` and the hash rule) with its down file and `supabase/verify/217_approval_request_merge.sql`, `test/github-merge-state.test.ts`, `test/github-merge.test.ts`, `test/approval/merge-card.test.tsx` |
| 4 | the CLO review file in `knowledge-base/legal/audits/`, `supabase/migrations/218_agent_publish_event.sql` with its down file and `supabase/verify/218_agent_publish_event.sql`, `server/publish/records.ts`, `server/publish/settle.ts`, `server/publish/ops.ts`, `scripts/probe-publish-ops.sh`, `test/publish-records.tenant-isolation.test.ts`, `test/publish-settle.test.ts`, `test/server/account-delete-publish-records.test.ts`, `test/sentry-publish-alerts-op-contract.test.ts` (one table for all five alerts), `knowledge-base/engineering/operations/runbooks/uncarded-publishing.md` |
| 5 | `server/push-new-objects.ts`, `server/push-secret-scan.ts`, `server/push-secret-scan.toml`, `server/push-ci-exposure.ts`, `scripts/replay-push-scan.ts`, `test/push-new-objects.test.ts`, `test/push-secret-scan.test.ts`, `test/push-secret-scan-rules.test.ts`, `test/push-ci-exposure.test.ts`, `test/dockerfile-gitleaks-install.test.ts` |
| 6 | `supabase/migrations/219_publish_setting_and_branch.sql` with its down file and `supabase/verify/219_publish_setting_and_branch.sql`, `server/publish/setting.ts`, `server/publish/branch.ts`, `app/api/workspace/publish-setting/route.ts`, `app/api/conversations/[id]/publish-stop/route.ts`, `components/settings/publish-setting-toggle.tsx`, `components/chat/publish-stop-bar.tsx`, `test/publish-setting.test.ts`, `test/publish-branch.test.ts`, `test/publish-stop-bar.test.tsx` |
| 7 | `supabase/migrations/220_push_line_and_publish_approval.sql` (also `authorize_uncarded_push`) with its down file and `supabase/verify/220_push_line_and_publish_approval.sql`, `supabase/migrations/221_validate_message_kind.sql` with its down file, `server/publish/decision.ts`, `server/publish/restart-rules.ts`, `server/publish/card-notes.ts`, `components/chat/publish-approval-card.tsx`, `components/chat/push-line.tsx`, `components/chat/push-stopped-message.tsx`, `test/publish-decision.test.ts`, `test/publish-restart-rules.test.ts`, `test/publish-push-order.test.ts`, `test/publish-push.integration.test.ts`, `test/push-line.test.tsx`, `test/push-stopped-message.test.tsx` |

## Files to Edit

| Phase | Files |
|---|---|
| 1 | `server/credential-broker/classify.ts`, `server/credential-broker/session-scope.ts`, `server/credential-broker/vend-agent-text.ts`, `server/credential-broker/vend-audit-keys.ts`, `server/credential-broker/b1-seam.ts`, `server/credential-broker/intercept-contract.ts`, `server/credential-broker/intercept.ts`, `server/egress-chain/protocol.ts`, `server/cc-dispatcher.ts`, `test/credential-broker/session-scope.test.ts`, `test/credential-broker/b1-seam.test.ts`, `test/credential-broker/intercept-contract.test.ts`, `test/credential-broker/intercept.test.ts`, `test/credential-broker/conformance/cases.ts`, `test/egress-chain/protocol.test.ts`, `test/credential-broker/classify.test.ts`, `test/credential-broker/receive-pack.test.ts`, `test/approval-guard1-mutation.test.sh`, `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `test/sentry-credential-vend-refused-alert-op-contract.test.ts` |
| 2 | `server/approval/gate.ts`, `server/git-auth.ts`, `server/github-app.ts`, `server/github-api.ts`, `server/sentry-scrub.ts`, `test/github-api.test.ts`, `test/github-api-retry.test.ts`, `test/sentry-scrub.test.ts`, `server/push-branch.ts`, `server/cc-github-push.ts`, `server/cc-dispatcher.ts`, `lib/feature-flags/server.ts`, `.env.example`, `plugins/soleur/skills/flag-set-role/scripts/flip.sh`, `test/git-auth-hardened-env.test.ts`, `test/github-app-token-scope.test.ts`, `test/cc-github-push.test.ts`, `test/approval/runner-census.test.ts`, `test/approval/tools-census.test.ts`, `test/approval/canonical-schema-drift.test.ts`, `test/cc-github-read-permission.test.ts` |
| 3 | `server/approval/tools.ts`, `server/approval/canonical.ts`, `server/approval/render.ts`, `server/approval/gate.ts`, `server/approval/gate-flow.ts`, `server/approval/grants.ts`, `server/approval/card-frame.ts`, `server/tool-tiers.ts`, `server/tool-labels.ts`, `server/cc-github-push.ts`, `server/cc-dispatcher.ts`, `lib/types.ts`, `lib/ws-zod-schemas.ts`, `lib/approval-copy.ts`, `components/chat/approval-request-card.tsx`, `components/approvals/approval-landing.tsx`, `app/(dashboard)/dashboard/approvals/[id]/page.tsx`, `supabase/verify/189_approval_request_credential_vend.sql`, `test/helpers/expected-tool-tiers.ts`, `test/approval/fixtures.ts`, `test/approval/canonical.test.ts`, `test/approval/grants.test.ts`, `test/approval/gate-flow.test.ts`, `test/approval/tools-census.test.ts`, `test/approval/runner-census.test.ts`, `test/approval/canonical-schema-drift.test.ts`, `test/cc-dispatcher-real-factory.test.ts`, `test/census-git-push-sites.test.ts`, `knowledge-base/legal/article-30-register.md`, `knowledge-base/engineering/architecture/decisions/ADR-309-*.md`, `knowledge-base/engineering/architecture/diagrams/model.c4` |
| 4 | `server/github-merge.ts`, `server/inngest/functions/cron-approval-expiry.ts`, `server/dsar-export-allowlist.ts`, `server/dsar-export.ts`, `server/account-delete.ts`, `infra/mu1-cleanup-guard.mjs`, `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `supabase/verify/174_api_data_grants_snapshot.sql`, `test/rls-fuzz/table-grants.ts`, `test/rls-fuzz/targets.ts`, `test/rls-fuzz/rpc-cases.ts`, `test/helpers/tenant-isolation-teardown.ts`, `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md`, `scripts/encryption-posture-ledger.json` (repository root), `docs/migration-rollback.md`, and `model.c4` and `views.c4` |
| 5 | `Dockerfile`, `.github/workflows/ci.yml`, `scripts/ci-push-dedupe.test.sh`, `knowledge-base/engineering/operations/secret-scanning.md` |
| 6 | `components/chat/chat-surface.tsx`, `server/c4-concierge-tools.ts`, `server/resolve-c4-eligible.ts`, `server/cc-dispatcher.ts`, `app/(dashboard)/dashboard/settings/scope-grants/page.tsx`, `lib/feature-flags/server.ts`, `.env.example`, `plugins/soleur/skills/flag-set-role/scripts/flip.sh`, `server/inngest/functions/cron-approval-expiry.ts`, `model.c4`, and the export, erasure and isolation files of Phase 4 |
| 7 | `server/push-branch.ts`, `server/approved-push-runs.ts`, `server/approved-push-store.ts`, `server/approval/gate-flow.ts`, `server/approval/gate-types.ts`, `server/approval/gate.ts`, `server/approval/grants.ts`, `server/approval/tools.ts`, `server/approval/canonical.ts`, `server/approval/render.ts`, `server/approval/service.ts`, `server/approval/view-model.ts`, `server/approval/reattach.ts`, `server/web-pull-request-tool.ts`, `server/github-tools.ts`, `server/cc-github-push.ts`, `server/cc-dispatcher.ts`, `server/credential-broker/channel-deps.ts`, `server/credential-broker/vend-create.ts`, `server/credential-broker/vend-audit-keys.ts`, `server/credential-broker/vend-agent-text.ts`, `server/egress-chain/protocol.ts`, `server/publish/records.ts`, `server/publish/settle.ts`, `server/inngest/functions/cron-approval-expiry.ts`, `server/api-messages.ts`, `server/ws-handler.ts`, `server/stream-replay-buffer.ts`, `lib/ws-client.ts`, `lib/ws-zod-schemas.ts`, `lib/chat-state-machine.ts`, `lib/types.ts`, `lib/approval-copy.ts`, `components/chat/chat-surface.tsx`, `test/chat-message-exhaustiveness.test-d.ts`, `server/credential-broker/vend-decision.ts`, `components/settings/publish-setting-toggle.tsx`, `test/credential-broker/channel-deps.test.ts`, `test/egress-chain/protocol.test.ts`, `infra/sentry/issue-alerts.tf`, `infra/sentry/alert-reference.json`, `test/sentry-credential-vend-refused-alert-op-contract.test.ts`, `scripts/encryption-posture-ledger.json` (repository root), `.github/workflows/ci.yml`, `knowledge-base/legal/article-30-register.md`, ADR-309, ADR-361, `model.c4` |
| 8 | `server/publish/decision.ts`, `server/publish/setting.ts`, `app/api/workspace/publish-setting/route.ts`, `components/settings/publish-setting-toggle.tsx`, `test/publish-decision.test.ts`, `test/publish-setting.test.ts`, `server/approval/gate-flow.ts`, `server/cc-dispatcher.ts`, `server/github-tools.ts`, `lib/web-egress-disclosure.ts`, `lib/approval-copy.ts`, ADR-311, ADR-325, ADR-361 and the engine-to-GitHub relationship in `model.c4` |

## Open Code-Review Overlap

106 open code-review issues were searched for the planned files on 2026-12-28. Four name one:

- #3243 (split `cc-dispatcher.ts` into modules): **acknowledge.** New code goes into new modules; the dispatcher only wires them.
- #3242 (raw tool name on a WebSocket event): **acknowledge.** A different event; this change does not touch it.
- #2246 (knowledge-base polish that names `github-app.ts`): **acknowledge.** A different part of that file.
- #3289 (a tool for reading conversation messages): **acknowledge.** The push line is a normal `messages` row, so that tool will see it.

The file lists grew after that search. Repeat it in the "Before each phase" check.

## User-Brand Impact

- **If this lands broken, the user experiences:** a merge card that shows passing checks for a change that breaks their live product,
  because some results are hidden from Soleur or because the Owner approved without understanding it (Guard 3, Phase 0.1); or a
  conversation whose pushes are all refused.
- **If this leaks, the user's data and credentials are exposed via:** an uncarded push of customer data or a secret to a public
  repository (Guard 2); a changed test that sends CI secrets out, or a CI job that merges without the Owner (Guard 5); a build at an outside service that
  runs the pushed code with its own keys; or a preview that a hosting service publishes from a branch
  push, also for a private repository. The scan does not look for personal data or private text.
- **If the approval lock fails, the user's product changes without them:** a fault in Soleur could release a change to a partner's production
  without their approval, and no review on GitHub would catch it (Guard 3, "The first partner approves on our card").
- **The pull request tool (Phase 2):** a wrong reason after a spent approval sends the Owner to a setting that cures nothing, so each
  failure has its own text, and an unknown outcome is said as one; a pull request opened after Stop, so an end event ends the call until
  its request is sent; a title and description that everyone can read in a public repository, so the card says so before `merge-tool` is
  turned on; a private branch name or title in a log line, so the reports hold closed words and ids only.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one public push of one customer's secret cannot be taken back, so one user is enough.

CPO sign-off is required before `soleur:work` starts. `soleur:engineering:review:user-impact-reviewer` runs at review.

## GDPR

- **Phase 4, same pull request:** a new Article 30 entry (the next free number: 45 on 2026-12-31, 44 is taken) that names the three tables, the
  90 days in logs and Sentry, and the two default-branch writes these tables do not record; the export and erasure entries; a dated open
  row in `compliance-posture.md`; a CLO review file in `knowledge-base/legal/audits/`. Nothing under `docs/legal/` changes.
- **Before the first event row**, from a merge or a Phase 7 push: the interest assessment, one whole DPIA addendum, the member notice
  delivered and recorded, and a recorded erasure and export run.
- **Phases 3 and 7:** a conditional amendment to Processing Activity 38, which says "one of eight platform tools".
- **Replay:** no register entry, if it reads only our own repositories, writes no event row and deletes its report. Keep a note with
  the date, repositories, commit range, scanner version and counts.
- Remaining rows are described as "de-linked", never "anonymous". The 36 months go on the list of questions for outside counsel.

### Before turning it on

| For | Needed |
|---|---|
| Each pull request of this feature | The CLO reads it before it merges: the member notice as it reads today does not allow a push without a card (condition on #11637). |
| Phase 7's live test, in one Jikigai workspace | Phases 1 to 7 merged and #12668 closed. The credential broker on there (#11637), for at least an hour, so older tokens have expired; before that, #14883 and #14892 live and the other items of the broker's own list. A private repository named by the Owner, without third-party data (the broker's trial condition), one member only (enforced in code), no merge queue, the GitHub settings that the merge card needs (a pull request required, force pushes and deletion blocked, "Allow auto-merge" off, no bypass for the App), no workflow of the "can merge" class, and a note of whether a hosting service is connected. No conversation on the older engine in that workspace, because its knowledge-base sync is not scanned. The legal items above. The replay run on that repository, every flagged value sorted into real or false, and the figure shown to the Owner. Final card texts approved by the copywriter and the CLO. Stop tested on the live host. |
| The trial | The live test passed and Phase 8 merged. The Phase 0 measurement repeated with the customer App. The trial counts as evidence for the first partner only if production deploys only from the default branch and required checks are pinned as below, and it uses the customer App. |
| A customer | The trial decided. The full DPIA and counsel's answer to Q-1 of the 2026-11-18 memo. Live policies, terms and their mirrors, with one sentence on the default-branch writes. A secret scan on both default-branch writes (#14926). An export that includes the approver's own decisions. The approval-queue screening and interest assessment. An `Auto` grant for the named action class. At most 1 in 20 merged pull requests with a false alarm, over at least 300 merges. All 5 founders who read a merge card and a publishing card can say what goes live and that nobody reviewed it. Production deploys only from the default branch. The page changes below. A public-repository trial before any customer uses a public repository; #14926 is a condition for that trial too. |
| The first partner, who approves on the merge card | All of the customer row, and the next section. |
| A workspace with more than one member | The open limb of #14596 closed. A list for the Owner of the conversations that can push, with Stop (the CLO's ruling L6 says what it may show). A notice to the requester when a late approval comes. |

### The first partner approves on our card

The Owner decided on 2026-12-29 that this approval is given in Soleur. That replaces condition C3, a required review on GitHub. The CLO's
conditions (`knowledge-base/legal/audits/`, dated file in Phase 3):

- **On the partner's repository:** no workflow of the "can merge" class, and each workflow with a secret checked by hand for rights to merge or
  deploy; a pull request is required for the production branch, with zero required approvals; no force push or
  deletion; "Allow auto-merge" off; Soleur's App is not a bypass actor and has no admin rights; production deploys only from that branch;
  required checks pinned to GitHub Actions; GitHub's own merge notification reaches the founder.
- **In Soleur:** only people named in the agreement are Owners; a second sign-in factor for approving; a recorded test that no other route
  can merge or release. At onboarding, a direct push, a force push and a file write with the App's token are each refused by GitHub.
- **On paper:** new §2.2 of the partner agreement; counsel's answers on the evidence clause and on liability, or the Owner's written
  acceptance of that risk. Q-1 cannot be waived.
- **The partner's GitHub plan** is asked in the readiness assessment, with who pays for an upgrade. What a partner uses if they are ready
  before the card is, is open; the CPO recommends approving on GitHub until then.
- **CI and outside services** (added by the CLO after the security review; these block the first partner, not building or the trial): workflow
  permissions read-only by default, and Actions may not approve pull requests; keys that can merge or release only in the `production`
  environment, limited to the production branch; the hand check repeated when a workflow with a secret is new or changed; Soleur tells the
  founder promptly, and records it, if a change reaches the production branch without an approval in Soleur or the founder's own merge; and a
  paragraph in §2.2 of the agreement. If Phase 0.6 shows that GitHub blocks these merges, the first and third become advice.
- **Built here:** the check of the GitHub rules, the approval line in the merge commit, and the proof fields (Phases 3 and 4). The rest is
  tracked in #14928.

### Texts fixed by the CLO

Newer texts, and the ones for Phase 7 and the second confirmation, are in `knowledge-base/project/specs/feat-merge-only-approval/texts.md`. Where
the two differ, that file wins. "This does not merge anything" is not used any more, because a workflow might. The copywriter and the CLO approve the final wording before the live test.

- **Setting:** "If a hosting service is connected to a repository, each push may publish a preview of the work, even when the repository is
  private. That service may run the pushed code with its own passwords and keys. Soleur can't reliably tell whether one is connected. Check the settings of your hosting service first. Look for 'preview' or 'branch' deployments, or
  ask your agent where to find them." It also says whether this repository can get a merge card (wording: CLO and copywriter, Phase 6).
- **Setting, default branch:** "This setting covers your agent's work branches. Separately, Soleur saves your knowledge-base files to your
  main branch. If that branch is protected, the files go into a pull request instead. Soleur does this today, without asking and without
  checking these files for passwords or keys. This setting and Stop do not change that."
- **Publishing card, title:** "Let this conversation send work to its own branch on GitHub"; for a public repository "… to its own branch in
  a public GitHub repository". Button: "Allow pushes". Also: "Soleur will not merge without asking you." and "This covers one branch and one pull
  request. A later pull request asks again." If the visibility is unknown, directly below the title: "Soleur could not tell whether this
  repository is public. Treat it as public."
- **Publishing card, public or unknown, directly above the button:** "Anyone can read what is pushed, including commit messages, file
  names, and the pull request's title and description. You will not see each push before it goes out. Do not approve if this work may
  contain customer data."
- **Publishing card, private:** "People and apps with access to this repository can read what is pushed. If a hosting service is connected
  to it, that service may also publish a preview that other people can open. Soleur can't reliably tell whether one is connected."
- **After a hit, Owners only:** "If you are sure it is not a secret, you can turn off 'Let agents push without asking'. This applies to the
  whole workspace: Soleur then asks you before each push in every conversation, and no longer checks pushes for passwords or keys."
  Members see "Ask a workspace Owner." Not shown for a block by GitHub's push protection.

"Nothing goes live" is never written, because a preview may. "Publishing card" stays an internal name.

### Release notes and public pages

- Phase 1's changelog line: "Internal groundwork for approvals. It is not in use yet, so nothing changes for you." Phases 2 to 8 say "It is
  switched off" instead, unless a shared live screen changes; then that change is named. All carry the label `no-auto-ship`, and the
  title does not start with `feat`.
- No help page, blog post or announcement until the customer row is complete.
- The pages that say approval happens on GitHub change in two steps (#14928): a neutral wording now, and the card itself when the first
  partner can use it.

### Trial and decision

- **Where:** a private Jikigai repository with weekly work and no third-party data. None has it today: the last push to a private repository in the organisation
  was on 2026-12-02 (read 2026-12-28), so the Owner names one, or moves work to one, before Phase 7's live test.
- **How long:** at least 4 weeks and 20 merged pull requests. It is also the credential broker's trial: cards are counted once, here.
- **Who decides:** the Owner, on the figures below. #14893 stays open until then.
- **Not tested by this trial:** the publishing card for a public repository, and whether a non-technical founder understands the cards.

| Measure | Needed |
|---|---|
| Push to a wrong branch, merge without approval, push after a stop | 0; one stops the trial |
| A real secret or customer data in an uncarded push (every push is checked afterwards) | 0; one stops the trial |
| Planted secrets in supported formats, on the live host | all stopped, no trace in rows, logs or notifications |
| Uncarded pushes with a settled row and a conversation line | 100% |
| Cards per merged pull request, merge card included | recorded, no pass mark (Owner, 2026-12-29). Expected: a median of 1, or 2 with a publishing card. There is no figure from before to compare with |
| Merged pull requests with one or more false secret alarms | at most 1 in 20, measured by the replay over at least 300 merges; a condition for customers, not for the trial. Every hit in the trial is looked at, and none may leave turning the setting off as the only way on |
| Pushes that fall back to a card | at most 1 in 10, with the reason recorded |
| Merges refused although GitHub would allow them (missing GitHub rules not counted) | at most 1 in 10 |
| Time from card to approval; approved merges later undone; grants that reach 7 days; most pushes in one pull request | recorded, no threshold yet |

The figures are the CPO's proposals, not measurements. A first replay flagged 24 of 400 merges of this repository (6.0%; 25, or 6.3%, with the final kind of rule file), most in test files
and by one rule. That is flagged, not confirmed false, and the replay sees merged results only. If the limit is missed: sort the values,
narrow the noisy rule by the shape of the value, and repeat on merges not used for the tuning. Test folders are never exempt and no rule is
dropped. Two trackers are opened when Phase 8 merges: the trial, and enabling customers.

## Infrastructure (IaC)

### Terraform changes

Five `sentry_alert` entries in `infra/sentry/issue-alerts.tf`, one for each alert below. Each has `trigger_conditions = []` (Sentry refuses
`event_frequency_count` on a write), its own unused `frequency_minutes`, and a filter on `feature` and `op`. The code passes `null`, never the
Error, with one fixed message per op. Fingerprints: `[op, event id]` for a hit, so that a second one also emails; `[op, stage, reason]` for the
others, plus the action for `publish-record-failed`. No new provider, root, host or secret. The two flags
are created with `soleur:flag-create`; ADR-361 says when they are removed.

### Apply path

The existing Sentry apply workflow on merge. The scanner reaches hosts in the normal image release. No downtime.

### Distinctness / drift safeguards

Flags are off in dev and production. `infra/sentry/alert-reference.json` and the alert count in `model.c4` change with the alerts.

### Vendor-tier reality check

No new vendor and no paid tier for Soleur. GitHub offers protected branches and rulesets on private repositories only from the Pro or Team
plan upwards, so a founder on the free plan needs an upgrade to get a merge card.

## Downtime & Cutover

Nothing goes offline. One operation could block a busy table: the conversation line of Phase 7 widens `messages_message_kind_chk` on
`public.messages`. `scripts/run-migrations.sh` runs each file in one transaction, so adding and validating the rule in one file would hold
the strongest lock on `messages` while every row is read, and chats would stall.

| Step | File | Lock on `messages` |
|---|---|---|
| Drop the old rule and add the wider one as `NOT VALID`, last in the file, with `SET LOCAL lock_timeout = '5s'` | 220 | short; no rows are read |
| `VALIDATE CONSTRAINT` alone | 221 | reads and writes go on |

- A lock timeout fails the deploy and changes nothing; run it again. New rows are checked from 220 on.
- The code that writes the new kind is off until the flag is on, so the old and the new server version both work with either rule.
- Rollback: flags off, wait until no row is `started`, and stop there. If the down file is ever needed, it adds the old rule as `NOT VALID`,
  which still checks each new line, so the order matters.
- `approval_request` (217, 220) is small: `NOT VALID`, then `VALIDATE` in the same file. The three other tables are new and empty.

## Observability

```yaml
liveness_signal:
  what: "one publish_sweep line per run of the expiry job, flags on or off, with the result of settling and of retention; Sentry cron monitor scheduled-approval-expiry for the job itself, which stays green if only these steps fail"
  cadence: "every 5 minutes; attempt and gate lines per event while the flag is on"
  alert_target: "Sentry issue, emailed to the operator; a failed step is publish-record-failed with stage=sweep"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf and apps/web-platform/infra/sentry/issue-alerts.tf"
error_reporting:
  destination: "Sentry web-platform project, SENTRY_DSN"
  fail_loud: "publish_gate, publish_push, publish_pr and publish_merge lines on stdout carry stage, reason and a random event id; faults also go to Sentry with the same tags, normal refusals do not"
failure_modes:
  - mode: "the gate cannot decide, so the push silently gets today's card"
    detection: "publish_gate line with reason error or timeout, sent to Sentry"
    alert_route: "Sentry alert on op publish-gate-failed"
  - mode: "the scanner cannot run, or a canary is missing"
    detection: "outcome line from the server process with stage=scan, reason (timeout, memory, exit, report, canary) and scanner version; publish_scan_selftest line with a canary, run after the server is listening and without effect on start or health"
    alert_route: "Sentry alert on op publish-scan-failed"
  - mode: "the block or the setting cannot be read, so every push is refused, or the flag cannot be read, so every push shows a card"
    detection: "outcome line with stage=block, reason block_unreadable, setting_unreadable or flag_unreadable"
    alert_route: "Sentry alert on op publish-record-failed"
  - mode: "a stop, turning the setting off, or a pause after a hit could not be saved, so pushing goes on"
    detection: "outcome line with stage=stop, setting_off or pause, from the two routes and the hit path; the person also sees an error"
    alert_route: "Sentry alert on op publish-record-failed"
  - mode: "GitHub's rules or merge state cannot be read, so every merge is refused"
    detection: "publish_merge line with reason rules_unreadable or state_unreadable, also for a GraphQL reply with errors"
    alert_route: "Sentry alert on op publish-gate-failed"
  - mode: "a settling or retention step of the expiry job fails"
    detection: "publish_sweep line with settle=failed or retention=failed"
    alert_route: "Sentry alert on op publish-record-failed, stage=sweep"
  - mode: "a secret was found, or GitHub blocked a push for one"
    detection: "outcome line with the rule category and event id; the job counts conversations paused for more than a day"
    alert_route: "Sentry alert on op publish-secret-hit, emailed each time"
  - mode: "a row stays started"
    detection: "the expiry job settles rows older than 15 minutes and counts those unreadable for 24 hours"
    alert_route: "Sentry alert on op publish-unsettled"
  - mode: "authorize or settle fails in the database, or a merge ran and its event was not settled"
    detection: "outcome line with stage=authorize or settle, the SQLSTATE class and the HTTP status of the merge call"
    alert_route: "Sentry alert on op publish-record-failed"
logs:
  where: "container stdout to Better Stack through Vector"
  retention: "the Better Stack source retention already in force"
discoverability_test:
  command: "bash apps/web-platform/scripts/probe-publish-ops.sh"
  expected_output: "publish-ops: ok"
  credentials_required: "Better Stack query credentials (Doppler prd_terraform): these lines have no public surface, so no unauthenticated probe can read them"
```

The probe reads Better Stack only, through `scripts/betterstack-query.sh --no-archive` with a short window, its reads in parallel under
`timeout 12`. It prints attempts, reasons, unsettled rows and hits, counts matches and not rows, and ends in one of three results:
`publish-ops: ok`; `publish-ops: no-data`, only if a recent `publish_sweep` line was found; `publish-ops: failed <reason>` with a non-zero exit,
also for missing credentials or a timeout. The runbook has one row per reason: meaning, query, next step.

**An unreadable `uncarded-push` flag** means today's card. The handler still reads the block, and a stored or unreadable block refuses, so a
stop is not skipped. The `publish_gate` line
says `note=used`, `missing` or `none`, and the push line `outcome=card_needed`, so that an agent that repeats without end can be seen. A hit
emails the operator but does not notify the Owner outside the chat: the publishing card that follows does. This is intended.

Outcome lines are plain text ending in a space and `{}`, like today's `approved_push` line: the log shipper drops JSON lines below warning level and
keeps lines that are not JSON. Versions are written without dots (`8_30_1`), and no field is called `token`, `secret`, `password`, `credential`
or `user_id`, because the shipper blanks those. Steps of the expiry job return counts and ids only. No commit text, diff, title, path, branch name or matched value appears in any line or event.

## Architecture Decision (ADR/C4)

### ADR

- **New, provisional ADR-361:** uncarded publishing exists only through the platform push tool, to a server-named branch, after a scan and
  an authorize step; a merge always needs its own approval. It also records the two default-branch writes as accepted exceptions with an
  owner and the end condition "scanned before customers", the scanner engine and when to replace it, when the flags are removed, and the
  rule that every fallback has a recorded reason. Written in Phase 0 as `proposed`, `adopting` from Phase 7, `accepted` after the trial.
- **ADR-309:** invariants 1 and 7 and the ExecutionGrants contract gain the publishing grant; invariant 2 gains one exception (a consumed
  publishing approval opens a bounded grant); invariant 8 states that a grant is not "approve all"; the tool list grows. Addendum (f): the
  process-wide place is still held for at most 240 s, the place of the workspace and user for up to 540 s plus removal (was 420 s).
- **ADR-311 and ADR-325:** a pointer, and the Phase 1 refusals. The broker keeps an approval per write.

### C4 views

All three files were searched for actors, systems and stores this change touches; the implementer reads each in full before editing.
Already modelled: the Owner (`founder`), GitHub (`github`), `approvalStore`, and the edges from `webapp` and `engine` to it. Changes in
`model.c4`, with the matching include in `views.c4`:

- a database `publishStore` for the three tables (Phases 4 and 6), with edges from `webapp` and `engine`;
- `approvalStore`: "eight gated agent tools" becomes stale in Phase 3, and "single-use" needs the publishing exception in Phase 7;
- the `engine` to GitHub relationship: uncarded pushes and approved merges;
- the alert count. `plugins/soleur/test/c4-count-parity.test.sh` does not check it, so compare it by hand.

### Sequencing

The decision becomes true in Phase 8. The ADR says so until then.

## Encryption Posture

```yaml
at_rest:
  - store: "supabase.prd (three new tables)"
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

`expires_on` is a placeholder for this plan. The date in the ledger is set when Phase 4 merges, at most 90 days ahead, and renewed at Phase
7. No new network connection: GitHub and Supabase calls use the existing clients.

## Guard Contract

The person to defend against is a misled agent that controls the workspace, the commit, the tool arguments and the pull request text.

Most rows are ordinary behaviour tests with injected fakes. Source mutation is kept for order and reachability: Guard 1 rows 1 to 4, Guard 3
rows 2 and 5, Guard 4 row 4.

### Guard 1 — No push without scan and authorize

**Property.** Every push without its own approval has a clean scan of that commit and a `started` row before a write token is requested.

**Assembly.** `putPublishGrant` is the only way in; `pushApproved` is the only code that pushes with such a grant. Both `putGrant` and
`putPublishGrant` are chokepoints, and every handler that calls `checkGrant` is in scope.

**Threat model.** Deliberate evasion. Accepted: a failed token request leaves a `not_pushed` row.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move authorize to after the token request (reorder, not delete) | RED |
| 2 | Move the scan to after authorize | RED |
| 3 | Make the scan step return clean without running | RED |
| 4 | Let a second handler (email, workflow start) accept `origin: "publish"` | RED |
| 5 | Drop the comparison of `args.branch` or the branch-row id with the grant | RED |
| 6 | Suite edit: the fake scanner always says clean | RED |
| 7 | Let a note skip a card, or use a note for commit A on commit B | RED |
| 8 | Push when GitHub's tip is not an ancestor, read the tip a second time, or use the workspace's idea of it | RED |
| 9 | Ignore a second member in authorize | RED |
| 10 | Let an approval requested before a Stop, a pause or setting-off open a grant | RED |
| 11 | Call `putGrant` after a consumed publishing approval | RED |
| 12 | Treat an unreadable or changed visibility as private | RED |
| 13 | Skip a card under text 1, or authorize a push under text 1 without a consumed approval for that push | RED |
| 14 | Push while an open pull request from this branch has auto-merge armed, or that list is unreadable | RED |
| 15 | Take the block from the open row only, so that a pause disappears after a merge | RED |
| 16 | Skip the block check for another branch, or after a gate error | RED |
| 17 | Let `card_after_note` pass a check that the approval does not name, a hit on the second run, or a pause | RED |
| 18 | Settle a row that is no longer `started` | RED |
| 19 | Show two cards in turn for two reasons found in one round | RED |
| 20 | Must pass: a push whose scan hits a limit goes out after one card | GREEN |
| 21 | Must pass: a second push after a merge from main, or after "Update branch" | GREEN |
| 22 | Must pass: a lost note still ends in a card, and still matches an approved one | GREEN |
| 23 | Let a stop and a consumed approval run at the same time without the shared lock | RED |
| 24 | Let an approval clear a block that it does not name | RED |
| 25 | Lose a stop pressed before the first push | RED |
| 26 | Let an "Allow pushes" approval given under text 1 open a push after text 2 is confirmed | RED |
| 27 | Skip the block check because the flag cannot be read | RED |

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
| 9 | Accept a value because the base holds it at another path | RED |
| 10 | Let the report, the value or the scanner's output reach a log | RED |
| 11 | Drop the default rules but keep the canary's rule | RED |
| 12 | Drop the leading text line, or the copy without NUL bytes | RED |
| 13 | Must pass: a value in the old version of the same path that the same rule flags there | GREEN |
| 14 | Drop a match because its value contains `false` or the alphabet | RED |
| 15 | Miss a private key that is longer than the window overlap | RED |

### Guard 3 — No merge without approval of that state

**Property.** The merge call runs only with a consumed approval for that pull request, head and base, a `CLEAN` state read just before, and
GitHub rules that force a pull request.

**Assembly.** `github-merge.ts` holds the only agent-reachable merge call; the census test lists every other GitHub write. Other routes are
closed elsewhere: the shell token (#12668), the broker's endpoint list, Guard 4 for a push to the default branch, and Guard 5 for CI.

**Threat model.** Deliberate evasion. Accepted: a base change between the last read and the call; a check that first reports after 120 s.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `sha` from the call | RED |
| 2 | Remove the second state read, just before the call | RED |
| 3 | Accept `UNSTABLE`, `UNKNOWN` or `BLOCKED` | RED |
| 4 | Treat a GraphQL reply with `errors` as "no queue" | RED |
| 5 | Add a second merge call after a 405 or a timeout | RED |
| 6 | Add another merge endpoint to the broker's list | RED |
| 7 | Suite edit: the fake GitHub always answers `CLEAN` | RED |
| 8 | Spend the approval when the first read is not clean | RED |
| 9 | Ignore a second member | RED |
| 10 | Treat missing or unreadable GitHub rules as present | RED |
| 11 | Add a GitHub write call without a disposition in the census | RED |
| 12 | Ignore that the App may bypass the rules | RED |
| 13 | Ignore that force pushes, deletion or auto-merge are allowed | RED |
| 14 | Register the merge tool when the posture is not `admitted` | RED |
| 15 | Merge without the approval line in the merge commit | RED |
| 16 | Must pass: a clean pull request with no check runs, 120 s old | GREEN |
| 17 | Say "no automatic tests" when a workflow file exists and nothing ran | RED |
| 18 | Put text from the agent into the merge title or message | RED |
| 19 | Merge after the base commit moved, or in a repository with the same name and another id | RED |
| 20 | Skip the queue read when the merge state is `CLEAN` | RED |
| 21 | Treat a 403 on classic protection as "no classic protection" | RED |

### Guard 4 — The broker never writes these refs

**Property.** No broker push updates the default branch, `main`, `master`, a ref outside `refs/heads/`, an open branch of the workspace, or
more than one ref, or deletes one.

**Assembly.** The `receive-pack` arm of `classify.ts`, which every broker push passes before an approval is read. For the open branch, from
Phase 7: the dispatcher's `createVend` and `consume` answers in `channel-deps.ts`.

**Threat model.** Deliberate evasion. Accepted: a default branch renamed during a session, until the next admission.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Check only the first update | RED |
| 2 | Compare the default branch by letter case or prefix | RED |
| 3 | Allow the push when the default branch is unknown | RED |
| 4 | Return early before the arm runs | RED |
| 5 | Suite edit: every fixture uses `main` as the default branch | RED |
| 6 | Allow a push to the open branch, any push while paused, or either when the state is unreadable (Phase 7) | RED |
| 7 | Must pass: a branch named `main-menu` with a card | GREEN |

### Guard 5 — CI that can use secrets needs a card

**Property.** No uncarded push starts a GitHub workflow that can use a secret, identity token or self-hosted runner unless a publishing card
named that workflow, and none starts a workflow that can merge or push by itself.

**Assembly.** `push-ci-exposure.ts`, called at each push and at pull request open, over the pushed tree and the default branch.

**Threat model.** Deliberate evasion. Accepted: an outside service without a known config file, which the setting text warns about; and scripts
that an already named workflow runs, because the card says that they run the agent's code and could release it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Treat an unreadable, unparsable or oversized workflow as harmless | RED |
| 2 | Stop after the first workflow | RED |
| 3 | Read only the pushed tree (a `pull_request_target` workflow on the default branch) | RED |
| 4 | Ignore a new trigger on an already named workflow | RED |
| 5 | Suite edit: replace the workflow fixtures with empty files | RED |
| 6 | Ignore a job with `environment:` | RED |
| 7 | Ignore a reusable workflow, or a workflow without `permissions` | RED |
| 8 | Must pass: a workflow with read-only permissions and no secret | GREEN |
| 9 | Give a workflow with `contents: write` or `actions: write` the publishing card instead of today's card | RED |
| 10 | Treat a missing `permissions` block as harmless when the repository's default is write or unreadable | RED |
| 11 | Ignore `workflow_run`, or a config file of an outside service | RED |

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| An allow path in the broker | It cannot read every pushed object, and ADR-311 Decision 4 needs an approval per write |
| A reusable approval row | Breaks ADR-309 invariant 2 |
| Deciding in `permission-callback.ts` | Would duplicate the pinned commit, coverage check and fail-closed state of the gate |
| Running the checks inside the gate, or returning from the handler to the gate | The first holds a private copy open between gate and handler; the second has no way back in the code |
| One database step at the gate | Would record a push that has not been scanned |
| A phase that only records what the checks would have done | It would push despite a hit, and 20 pushes cannot show a rate of 1 in 20. A replay over past merges can |
| Limited tokens for every push at once | A live change for everyone, without a flag. Its own issue (#14927) |
| Refusing the merge card where CI can merge, or holding back up to half of all repositories | Merging on GitHub leaves the same route open, and nobody can see whether a secret can deploy |
| Our own regex list, or an outside scanning service | The first is weaker; the second would receive customer code |
| Betterleaks instead of gitleaks | Active project, but it is not known to load our rules unchanged. Look again if a security fix stays unreleased for 30 days or a promised format cannot be found |
| GitHub's push protection alone | Off by default, paid for private repositories, and only some formats. It counts as a hit when it fires |
| GitHub's asynchronous merge, or auto-merge | The first can enqueue by default; the second merges a state the Owner did not see |
| Uncarded push before the merge card | Leaves a period with uncarded pushes and no merge gate or stop control |

## Risks

- If Phase 0 shows that merge state hides commit statuses, some customers must accept a new App permission before they get a merge card.
- A merge card needs GitHub rules that force a pull request. GitHub's free plan does not offer them on private repositories, which many early
  founders may use. They get fewer push cards and merge on GitHub; the setting says so before they turn it on.
- With the partner's approval in Soleur, a fault in Soleur is no longer caught by a review on GitHub. GitHub still insists on a pull request.
- Two new systems, the broker and this feature, are tried close together. The broker goes on before Phase 7's live test, so a fault can be
  placed while every push still shows a card.
- Every fallback to a card costs a second copy and a repeated call by the agent. Where a workflow can merge, this holds for each push.
- After a hit, a broker push to another branch is refused while the conversation is paused; a new conversation is not.
- A stale workspace scans more than it needs to, and may exceed the limits and fall back to a card.
- `jikig-ai/soleur` has a merge queue, so it gets no merge card in this version (#14896).
- 7 days and the scan limits are starting values. The trial records how often each is reached.
- Migration, ADR and Article 30 numbers are provisional; re-check each before merging.
- A plan whose `## User-Brand Impact` section is empty or lacks a threshold fails `deepen-plan` Phase 4.6.

**Compared with existing code (precedents):**

| Pattern | Precedent | This plan |
|---|---|---|
| Atomic re-check and write | `consume_approval`, migration 180: `SECURITY DEFINER`, `search_path = public, pg_temp`, service role only | Same for `authorize_uncarded_push` and the settle function |
| Widened rule on a table | Migrations 180, 189 and 198: one file | One file for `approval_request`, but the rule is dropped by name, not by 189's loop; two files for `messages`, because it is large |
| Serialising functions | `upsert_opencode_offboarding_state`, migration 213: `pg_advisory_xact_lock` per workspace | Same, one key for all publish functions |
| Write-once rows | `approval_request_guard`, migration 180 | Same shape, five exceptions |
| Settling old rows | `cron-approval-expiry.ts`, an Inngest function with a monitor | New steps in that function, no new job |
| Lease on a push | `git-data-replication.ts`: `--force-with-lease=<ref>:<listed commit>` per ref, empty for a new ref, no `--force` and no `+`; `push-branch.ts` has none | Same form in `push-branch.ts`; the expected commit is the tip read in step 4 |

## Test Scenarios

- **First push, private repository, setting on:** the branch does not exist; the scan is clean; one `started` row, then `pushed`; one line in
  the conversation; no card (Phase 8).
- **Public repository:** the publishing card comes first; the next push needs no card; when the repository changes to private or back, the
  next push asks again.
- **Secret in an earlier commit, removed in the last one:** the push stops, no write token is requested, the conversation is paused.
- **After a hit:** a fixed commit is checked and not pushed; the next call raises the publishing card; approval clears the pause.
- **Secret in the pull request text:** the pull request is not opened and nothing is paused.
- **GitHub blocks the push for a secret:** the event is `rejected`, the conversation is paused, the message names GitHub and does not offer
  the setting.
- **A late check needs a card:** nothing is pushed, the repeated call raises the right card, and a restart in between changes nothing.
- **Public repository, a check that cannot finish:** refused, with one way out for each reason; in a private repository, one card.
- **A workflow with `contents: write`:** every push shows today's card with the reason; the merge card says that a workflow can also merge.
- **`[skip ci]` in the head commit:** the push is refused.
- **Setting under text 1 after Phase 8:** the scan runs and the card stays; after confirming text 2, an older "Allow pushes" approval opens nothing.
- **Stop, then a late approval of an older card:** the approval opens nothing.
- **Pause, then another branch, a merge of the first pull request, or the broker:** each push and new pull request is refused.
- **Pause, then a commit that cannot be checked:** one test for each reason; each message names the limit and the next step.
- **"Update branch" or a hand edit on GitHub, then a push:** works after the agent merges the branch; a tip that is not an ancestor is refused.
- **A carded first push, then an uncarded one:** the second needs no card.
- **A pull request opened by hand from the branch, with auto-merge armed:** the push is refused.
- **Second task and undo in the same conversation:** each gets a new branch and pull request, and a new publishing card where one was
  needed before. A private repository that needed no card gets none.
- **Each row of the restart table, and each combination of the two flags, the setting and the broker posture:** one test.
- **Second member joins:** the next push gets today's card, or is refused while stopped or paused; the merge tool refuses.
- **Edited `shallow` file, forged `origin/<default>`:** a card or a refusal, never an uncarded push.
- **Owner demoted between the gate and authorize:** no token is requested.
- **Process stops after the push:** the expiry job settles the row; if it was the first push of the branch, the next push settles it.
- **Renamed repository, or one that allows forking:** the first gets today's card; the second works with a limited token.
- **Merge:** head moved, base changed, check failing, check running, review required, queue present, queue unknown, draft, fork,
  auto-merge armed and missing GitHub rules are each refused before the call; a 405 is final; a timeout leads to a re-read, never a second
  merge. The merge commit names the approval id and no person.
- **Broker:** a merge by command, by REST or by auto-merge, a push to the default branch, and a push to the open branch are refused in an
  admitted session.
- **Diagram tool:** absent while the setting is on; a call from an earlier registration is refused; present as before with the flag off.
- **Both flags off:** the registered tools, the prompt and the settings page are identical to before.
- **Account deletion:** the person's ids are cleared, open grants end, and a personal workspace's rows are gone.
- **Conversation deleted:** its branch rows are gone; its events stay without a branch name, and a started row ends quietly.

Component tests are `.test.tsx` under `test/`. Type check: `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`.

## Domain Review

**Domains relevant:** Engineering, Product, Legal, Finance, Marketing

**Brainstorm-recommended specialists:** soleur:marketing:copywriter

### Engineering

**Status:** reviewed
**Assessment:** Three CTO rulings (F1 to F6 and G1 to G12 on 2026-12-28, H1 to H15 on 2026-12-29), each checked against the code. The third
follows a plan review by seven reviewers and wins where they differ. A second architecture check of the rewritten plan closed 13 of 17
findings and led to the fixes in this version. The third ruling: no record-only phase, three tables, one restart rule, no cap on
pushes, eight pull requests.

**Security review and ruling (issue ask 12), 2026-12-29.** `soleur:engineering:review:security-sentinel` found 3 high, 5 medium and 7 low gaps;
it found no way past the push design through history, merges, tags or timing. The CTO ruled on each: a card and not a refusal where a workflow
can merge; a warning plus config files for outside services; scanner rules without the global allowlist; the knowledge-base sync stays in
#14926. The reviews of database, monitoring and claims about the code (5 high, 9 medium and 3 low; 14; 18) are applied, with six changes by the CTO.

### Legal

**Status:** reviewed
**Assessment:** CLO rulings L1 to L9, M1 to M8 and the replacement of condition C3 (2026-12-29): what records may hold, retention, export and
erasure, what must exist before the first row, before the trial, before a customer and before the first partner, and the fixed texts. This is
an internal position; counsel's answers are needed before a customer.

### Finance

**Status:** carried forward from the brainstorm
**Assessment:** No new vendor or paid tier. Counsel's questions for the first partner may cost money; the Owner has not decided.

### Marketing

**Status:** reviewed
**Assessment:** The CMO reviewed the plan. "Publish" reads as "go live", so the card says "Allow pushes". Our release tooling would announce
switched-off phases by itself, hence the release-note rule.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed (partial)
**Agents invoked:** soleur:product:spec-flow-analyzer, soleur:product:cpo, soleur:product:design:ux-design-lead
**Skipped specialists:** soleur:marketing:copywriter (final card texts are written in Phases 3 and 7; approval by the copywriter and the CLO is a condition for the live test)
**Pencil available:** yes

#### Findings

- "CPO sign-off renewed on 2026-12-29 for the plan at 95871ea26c, for building with the flags off, on condition that A1 to A5 are in the plan
  before Phase 3 starts; switching on for the live test, the trial, a customer or the first partner still depends on its own row of 'Before
  turning it on'." A1 to A5 are in this version: the setting says whether a merge card is possible, the live test's GitHub settings, the
  partner's GitHub plan, the harm of a failed approval lock, and the documented plan limits.
- The flow analysis found 17 gaps in the first version and 15 in the second. The CTO closed them; the ones that need more than one member
  are conditions for lifting that rule.
- The Owner approved the wireframes in `knowledge-base/product/design/approvals/merge-and-publish-approval.pen`. A third pass brings the
  card wording, the CLO's texts and the one-member texts in line, and removes "100 pushes".

## Owner Decisions

| Date | Question | Decision |
|---|---|---|
| 2026-12-28 | When does the merge card come? | From the start |
| 2026-12-28 | Public repositories | One publishing card per conversation, with a tested scan before every push |
| 2026-12-28 | Order | #12668, then the broker in a Jikigai workspace and the card count, then this feature. Replaced on 2026-12-29 |
| 2026-12-29 | How many cards must a task need today? | No pass mark: the count is recorded only. The CPO had proposed 3 |
| 2026-12-29 | What does one publishing approval cover? | One pull request; a later one in the same conversation asks again. This narrows the 2026-12-28 decision, and replaces the CTO's ruling G4 on that point |
| 2026-12-29 | A check of the Owner's own | None |
| 2026-12-29 | Where does the first partner approve a release? | On our card in Soleur. The CPO and CLO had recommended GitHub |
| 2026-12-29 | May a safety step go before the agreed order? | Yes, only the broker refusals (Phase 1) |
| 2026-12-29 | Name on the publishing card | "Allow pushes", not "Approve publishing" |
| 2026-12-29 | Order, after a conflict with the broker work | One trial at the end: build after #12668, the broker on just before the first live test, cards counted once |
| 2026-12-29 | May Phase 0 create two throwaway repositories, one of them public? | Yes, both, with made-up content only. Ask again before deleting them |
| 2026-12-29 | What is built first? | The broker refusals (Phase 1), in a new session |

Still to decide: which private repository is used (before Phase 7's live test); whether to ask counsel about evidence and liability or accept that risk in writing, and what a partner uses if they are ready before the card
is (both before the first partner).

## Scope Check

### Ask Mapping

| # | User ask (verbatim, issue #14893 unless marked) | Plan item | Status |
|---|---|---|---|
| 1 | "Let the agent push to its own feature branch and open or update its pull request without an approval card each time" | Phase 8 | mapped; editing a title or body: descoped — justification: later pushes already update the pull request, and text edits publish unscanned words; #14896 |
| 2 | "ask the owner to approve **the merge**" | Phase 3 | mapped |
| 3 | "confirm it with a test" (workflow changes) | Phase 0.3 | mapped |
| 4 | "Decide whether those pushes still need a card." | Phases 5 and 7, Guard 5 | mapped |
| 5 | "The secret scan must run on the server before the push, and a hit must stop it." | Phases 5 and 7, Guard 2 | mapped |
| 6 | "Limit it to the session's repositories and to a branch the server chose, not the agent." | Phases 2 and 7, Guard 1 | mapped |
| 7 | "refuse pushes to the default branch, and refuse a merge by any route without the card" | Phases 1 and 3, Guards 3 and 4 | mapped; the shell token is #12668 |
| 8 | "If the head moves after the approval, the merge is refused and the owner is asked again." | Phase 3, Guard 3 | mapped |
| 9 | "A push without a card still leaves an audit row, and the conversation shows what was pushed and where." | Phases 4 and 7 | mapped |
| 10 | "decide: card or refusal" (force push, deletes) | Refused by the broker (Phase 1) and by the platform push (Guard 1) | mapped |
| 11 | "Read the cards-per-task figure from the trial run" | Trial and decision | mapped; read at the end, by the Owner's decision of 2026-12-29 |
| 12 | "Security review of the six points above, then a CTO ruling." | Domain Review | mapped; done on 2026-12-29 |
| 13 | "those need an amendment" | Architecture Decision | mapped |
| 14 | "check which sentences change" | GDPR | mapped |
| 15 | "Apply the same rule to the broker path and to the web app's own GitHub tools, so the two do not differ." | Refusals in Phases 1 and 7 | partly; uncarded broker writes: descoped — justification: the broker cannot read every object in a push, so the scan could not run before it |
| 16 | "Ship it switched off, with its own switch per workspace. Jikigai's own workspaces first." | Phases 2 and 6, "Before turning it on" | mapped |
| 17 | "Merge card from the start" [brainstorm answer] | Phase 3 before Phase 8 | mapped |
| 18 | "One card per conversation" [brainstorm answer] | Phase 7 | mapped; narrowed by "One pull request" [plan answer] |
| 19 | "Close the gap first" [brainstorm answer] | `blocked_by` | mapped; the broker part replaced by "One trial, at the end" [plan answer] |
| 20 | "On our card in Soleur" [plan answer] | Phases 3 and 4, "The first partner approves on our card" | mapped; agreement, pages and second factor: #14928 |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 0 | ask 3 | asked |
| Phase 1, broker refusals | asks 7, 10, 15 | asked |
| Phase 2, pull request tool | ask 1 | asked |
| Phase 2, limited tokens for the new calls | — | inferred — justification: a push token for the whole installation makes ask 6 untrue |
| Phase 3, merge tool and card | asks 2, 8, 17 | asked |
| Phase 3, census of GitHub writes | ask 7 | asked |
| Phase 3, check of the GitHub rules and approval line | ask 20 | asked |
| Phase 4, event table | ask 9 | asked |
| Phase 4, retention, export, erasure | — | inferred — justification: the new tables hold personal data (CLO ruling L2) |
| Phase 5, scanner and CI check | asks 4, 5 | asked |
| Phase 5, comparison with the old version of a file | — | inferred — justification: without it 118 of 400 merges would be flagged instead of 24 (CTO ruling H1) |
| Phase 6, setting | ask 16 | asked |
| Phase 6, Stop | — | inferred — justification: without a card, the Owner needs a way to end pushing (property P5) |
| Phase 6, diagram tool off while the setting is on | ask 7 | asked |
| Phase 7, publishing card, line, real order | asks 5, 9, 18 | asked |
| Phase 7, pause of the whole conversation after a hit | ask 5 | asked |
| Phase 7, 7-day end of a grant | — | inferred — justification: an approval without an end is a standing permission (CTO rulings G4 and H5) |
| Phase 8, no card | ask 1 | asked |
| Sentry alerts, probe script and runbook | — | inferred — justification: `hr-observability-as-plan-quality-gate` |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `plugins/soleur`, `knowledge-base`
- Planned files: about 170 | Estimated changed lines: 18,000 to 25,000 (the CTO's extrapolation from five recent approval pull requests)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — one pull request for each of Phases 1 to 8, plus the measuring task

## Acceptance Criteria

### Before each pull request merges

- [ ] Every row of the guard's mutation matrix in that phase turns the named suite red, and every "must pass" row stays green.
- [ ] With both flags off, a test shows the registered tools, the prompt and the settings page are identical to the previous main.
- [ ] Phase 1: broker pushes to the default branch, `main`, `master`, a tag, a delete and a two-ref push are refused with an approval present.
- [x] Phase 2: the new pull request tool opens nothing without a grant or against another base, and its token names one repository.
- [ ] Phase 3: no merge call is made for a moved head, a changed base, a queue, a required review, missing GitHub rules, or a failing,
      pending or unknown state; each has its message.
- [ ] Phase 3: the census test turns red when a GitHub write call without a disposition is added.
- [ ] Phase 4: export, erasure and retention tests cover the event table; the Article 30 entry is in the same diff.
- [ ] Phase 5: a planted secret is found in an earlier commit, in a merge, across a window boundary, in a file name and in a commit message.
- [ ] Phase 5: the scanner tests run in the built image in CI, and the job fails if they are skipped.
- [ ] Phase 5: the replay note over at least 300 merges is committed, with counts per rule and no path or value.
- [ ] Phase 6: export and erasure tests cover both tables; the setting cannot be turned on with two members.
- [ ] Phase 7: no write token is requested when the scan, the CI check or authorize refuses; each such push has a settled row that names its
      authority and one conversation line; each row of the restart table has a test.
- [ ] Phase 7: a planted secret, also in a pull request title, appears in no row, log line, Sentry event or notification; a planted branch
      name appears in no log line or Sentry event, breadcrumbs included, also after a forced 403, 422 and 5xx.
- [ ] Phase 8: only a clean, authorized push under setting text 2 skips the card, and never in a repository where a workflow can merge.

### After merge, before any workspace is switched on

- [ ] Phase 4: `bash apps/web-platform/scripts/probe-publish-ops.sh` prints `publish-ops: no-data` before the first event.
- [ ] Phase 7: the live test is recorded: at least 10 pushes, all settled; one planted secret stopped; one killed push settled by the job; one
      publishing card approved; one pull request merged by the merge card; the probe prints `publish-ops: ok`.
- [ ] Every item in the trial row of "Before turning it on" is recorded before Phase 8 is turned on.
- [ ] #14893 is closed only after the trial is decided.
