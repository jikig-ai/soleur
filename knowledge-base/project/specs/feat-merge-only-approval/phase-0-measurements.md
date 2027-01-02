---
title: "Phase 0 measurements for merge-only approval"
date: 2027-01-01
issue: 14893
repeat_after: 2027-03-02
---

# Phase 0 measurements

Measured on 2027-01-01 against github.com, in two throwaway repositories of our organisation (Team plan): one private, one public, with
made-up content only. Tokens were installation tokens limited to those two repositories. Each row was read with the customer App
(`soleur-customer`, `administration: read`, no `statuses`, no `workflows`) and, unless it says otherwise, with `soleur-ai` too; both gave the
same answers. All tokens were revoked afterwards.

Token names used below:

| Name | Permissions |
|---|---|
| merge token | `contents: write`, `pull_requests: write` |
| read token | `contents`, `pull_requests` and `checks`: read |
| rules token | the read token plus `administration: read` |

## 0.1 Merge state without `statuses`

| Pull request | `mergeStateStatus` | `reviewDecision` |
|---|---|---|
| One failing commit status, no check run | `UNSTABLE` with every token | none |
| One pending commit status, no check run | `UNSTABLE` (customer App only) | none |
| No status at all | `CLEAN` | none |
| Waits for a required review (ruleset) | `BLOCKED` | `REVIEW_REQUIRED`; the merge call answers 405 |

- The first read of a pull request after a change answered `UNKNOWN` once and the right state a moment later. One more read is needed, as planned.
- The name of a commit status stays hidden: `statusCheckRollup.state` reads `FAILURE`, but its contexts answer `FORBIDDEN`. So the card can
  say that a check is failing, not which one, when the check is a commit status.
- A merge call with an old `sha` answers 409 "Head branch was modified".

**Decision:** the merge state is the gate. No App change.

## 0.2 Queue, rules, bypass and auto-merge

| Question | Answer |
|---|---|
| Queue set by classic protection | `mergeQueue(branch)` and `isMergeQueueEnabled` show it to every token. The REST rules (`[]`) and the classic protection reply do not |
| Queue set by a ruleset | Both GraphQL fields and the REST rules show it, to every token |
| `mergeStateStatus` on a branch with a queue | **`CLEAN`**. The merge state alone does not reveal a queue |
| Merge call on a branch with a queue | 405 "Changes must be made through the merge queue", nothing merged |
| Classic protection | Merge and read token: 403. Rules token: readable, with `enforce_admins`, force pushes, deletions and the list of Apps that may bypass. No classic protection: 404 "Branch not protected" |
| Rules of a ruleset | Readable with every token, the merge token included |
| `current_user_can_bypass` | `never` without a bypass; `always`, `pull_requests_only` or `exempt` when the App may bypass. Readable with every token |
| `bypass_actors` | Left out of the reply for every App token |
| "Allow auto-merge" by REST | Needs `contents: write`; the field is missing otherwise |
| "Allow auto-merge" by GraphQL (`autoMergeAllowed`) | Right answer, on and off, with the read token too |
| Direct write to the protected branch by the App | Refused (409), classic and ruleset, also when classic protection exempts admins |

**Decisions**

| Row in the plan | Result |
|---|---|
| Classic protection is readable with `administration: read` | Yes: use it, with a rules token of its own. The merge token cannot read it. 404 means "no classic protection"; 403 means unreadable |
| `current_user_can_bypass: never` for rulesets | Yes: use it. Any other answer or a missing field counts as unreadable or as a bypass |
| Rulesets cannot be judged | Does not apply |
| "Allow auto-merge" needs `contents: write` | Only by REST. Read it by GraphQL with the read token; no extra write token |

## 0.3 Workflow files

| Action by the App, without `workflows` | Answer |
|---|---|
| `git push` of a commit that adds or changes a workflow | Refused: "refusing to allow a GitHub App to create or update workflow ... without `workflows` permission" |
| The same through the file API (`soleur-ai` only) | 403 |
| Merge a pull request that contains a workflow | **Merged** |
| Push a branch that merged a workflow change from the default branch | Accepted |

So GitHub stops the push, not the merge: a person's pull request with a workflow change can be merged by our card.

## 0.4 Push protection

- It is **off** on a new public repository in our organisation. Four pushes of made-up secrets went through.
- Switched on, it blocks App pushes for all four shapes tried (Stripe, Slack, GitHub, AWS): `GH013: Repository rule violations found`, with
  "Push cannot contain secrets", the kind, commit, path and line. The reply also holds a link that lets a person allow the secret.
- The file API answers 409 "Secret detected in content" (`soleur-ai` only).
- With the customer App only the Stripe shape was tried, by `git push`.

Our own scan therefore cannot lean on GitHub's.

## 0.6 Can a workflow merge by itself?

Private repository; a ruleset requires a pull request with no required approval and forbids force pushes and deletion. Default Actions permission: read.

| Job | Answer |
|---|---|
| 1. `contents: write`, merges its own pull request | **Merged**, as `github-actions[bot]` |
| 2. `pull-requests: write` only, the same | 403 |
| 3. `contents: write`, pushes to the default branch | Refused, GH013 "Changes must be made through a pull request" |
| 4. `actions: write`, starts another workflow | **Started and finished** |
| 5. The App reads the default Actions permission | Needs `administration: read`; the merge and read tokens get 403 |

**Decision:** the "can merge" class of Phase 5 stays, for `contents: write` and `actions: write`. `pull-requests: write` is not added.

## Not measured

- Rulesets set at organisation level, and repositories on the Free or Pro plan.
- GitHub Enterprise Server.
- What a workflow started by job 4 can merge. It runs with its own `permissions`.

Repeat before Phase 3 or 8 if this record is then more than 60 days old, and with the trial workspace's App before the trial.
