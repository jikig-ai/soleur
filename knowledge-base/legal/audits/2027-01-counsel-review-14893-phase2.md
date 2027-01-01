---
title: "Counsel review audit - #14893 phase 2 (pull request tool of web conversations, behind merge-tool): CLO Counsel Review Attestation"
type: counsel-review
date: 2027-01-01
issue: 14893
pr: 15098
related: [4672, 11534, 11637, 12469, 12668, 14595, 14596, 14662, 14892, 14940]
head_read: "08f345c5d28797ddd1318483be3d015510ac459b"
merge_base: "9c04e6350bd308f412970a5ad8e88398a4c4cf8d"
status: "SIGNED-OFF WITH OPEN CONDITIONS (CLO-agent-attested, Soleur-as-tenant-zero v1): C1 is met by the commit that adds this file and its pointers; C2 to C5 are open; F1 to F5 block any flag-on, not this merge"
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "BLOCKED for the merge of PR #15098 until C1 to C5 hold and the evidence for C3 to C5 is in the PR body; DISCHARGED for that merge from then on, with no new attestation (void if unmerged). It covers no flag-on. Internal CLO-agent attestation on draft material, not external legal advice."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - This file and the fourteen later_review pointers of section 5 are in the PR."
  - "C2 - The PR body carries the three corrections of section 4."
  - "C3 - The final head is pushed, and the required checks are green on it, the full type check and the approval mutation battery (Guard 1) included. The PR body names the commit and the runs."
  - "C4 - Read on the merge day and written in the PR body: merge-tool is off in dev and prd. FLAG_MERGE_TOOL is absent or 0, and Flagsmith has no feature merge-tool, or has it off with no override."
  - "C5 - #14893 and #14662 are open at the merge, and the PR body says so."
flag_on_conditions:
  - "F1 - The card text of section 3 is live."
  - "F2 - The dated notes to PA-38 and PA-2 of section 3 are in the Article 30 register."
  - "F3 - #14662 covers the new carriers of the workspace id and is done."
  - "F4 - The list under 'Before merge-tool is turned on' in the ADR-309 addendum of 2026-12-31 is met, and Phase 4 is merged."
  - "F5 - The CLO agent has re-read the assessment of #12469 for a session that can read a public repository and open pull requests in it."
re_evaluation_triggers: "1. A commit after the head read that opens a pull request where this version refuses, gives a token more, adds a field to a log line or a report, changes a text that a user or an agent reads, or changes a legal statement. This file, the pointers of C1 and a mechanical merge of main are excepted. OR 2. merge-tool is turned on anywhere, or a request to do so. OR 3. An installation-token-scope-mismatch event with cause level_not_asked in production. OR 4. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (2027-01-01, PR #15033 (#14436): trigger 1 above fires on the merge of that PR, by its letter only, for two log fields, one log line and the memo markers; the pull request tool, its approval card, its token and its texts do not change; answered in its addendum of 2026-12-30)"
---

# Counsel review audit - #14893 phase 2 (PR #15098): CLO Counsel Review Attestation

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** With `merge-tool` on, an agent in a web conversation can ask to open a pull request. The workspace Owner approves it on the card that already exists, and the server opens one pull request into the default branch of the connected repository. The flag is off in code by default (C4 confirms production).

**How this was checked.** I read the diff twice: the uncommitted state on 2026-12-31, and on 2027-01-01 the committed changes up to the head read, with the tool, its registrar and the reports in full. I ran no test. `apps/web-platform/.env.example` is in the diff and I did not read it.

## 1. What the code does

| Point | Checked against | Result |
|---|---|---|
| Nothing is sent without the Owner's approval | `checkGrant` in the handler of `buildWebPullRequestTool` | Holds. Without a grant for these arguments it refuses, also when the approval flow never ran |
| Only the default branch, only the connected repository | `pullRequestBranchProblem`, `assertRepoStillConnected` | Holds. Checked before the card and again before the request |
| Stop and the other end events | `onSend`, `markPushStarted` | Hold until the request is sent. Since the first reading, the last look comes after the token is there |
| The token | `tokenScopeOptions`, `scopeMismatch` | One repository, `pull_requests: write`. A reply with another repository, or with a higher level than asked for, is refused and its revocation is requested |
| Unknown outcome | `UNKNOWN_OUTCOME`, `findOpen` | Said as unknown. The tool does not send a second request |
| Stored data | the diff | No migration and no new stored field. The request is a PA-38 row, as on the earlier runner |

## 2. What is logged and reported

| Event or line | Holds |
|---|---|
| Log line "Web pull request" | outcome, pull request number, hashed user id, workspace id, conversation id |
| `web-pull-request`, a failure | closed words (stage, class, who refused, outcome, sometimes a cause or a lookup class), and the same three ids |
| A call that ended before the request was sent (`consumedAborted`) | tool name, path, what ended it, sometimes a close reason. No id |
| Refusal before a card (`invalidInput`) | closed reason, tool name, and the three ids, as for a push |
| Refusal for a missing grant | closed words, tool name, workspace id |
| `cc-merge-tool-registration`, only with the flag on | closed reason, hashed user id, workspace id |
| `cc-merge-tool-flag-resolve`, when the flag cannot be read | cause, hashed user id, workspace id |
| `approval-flag-read-failed` | gains the name of the flag |

- None of these holds a branch name, a title, a description or GitHub's text. The start of GitHub's answer to a refused token request is still logged by `github-app.ts`, as before.
- **The workspace id is not hashed.** For a solo workspace it is the Owner's user id. PA-8 (c) records this for server reports, and #14662 tracks the change of the code.
- **Two of these can occur with `merge-tool` off:** the warning when the flag cannot be read, and the name of the flag. They add no category, recipient or retention period, so no record changes now.
- **From the deploy on, whatever the flag says,** GitHub addresses in Sentry breadcrumbs and spans lose branch and file names and the query. They keep owner and repository, so an event can still link a conversation to a repository. This only removes data.

## 3. Rulings

- **L1. The sentence "Nothing is merged by this approval" may stay while the flag is off.** It speaks only of the approval. The card is already live on the earlier runner, and this PR shows it to nobody new.
- **L2. Before the flag is turned on, the whole `extra` text of `create_pull_request` becomes:**

  > Opens a pull request between these branches. This approval covers opening the pull request only; it does not review the changes on the branch. A workflow in this repository could still merge the pull request without asking you. Anyone who can open this repository on GitHub can read the title and description as soon as the pull request opens. If the repository is public, that is everyone. Do not approve if they contain passwords, keys or customer data.

  For this card it replaces "Soleur will not merge without asking you" of the feature's text file. The earlier runner shares the card, and I did not verify that promise there.
- **L3. No register edit now.** With the flag off, no pull request of this tool is opened and nothing new is stored.
- **L4. Before the flag is turned on, dated notes:** in PA-38, that GitHub receives the title and description, that everyone can read them in a public repository, that erasure in Soleur does not reach them, and that the logs gain the pull request number and outcome; in PA-2, the token with `pull_requests: write` for one repository.
- **L5. The reports of ended calls stay without ids.** The PA-2 amendment of 2026-12-26 names an identifier in the end event of a push as a re-open trigger. The pull request call shares that operation, and the push's own fields do not change.

## 4. Corrections to the PR body (C2)

1. "Each failure has its own text and one report with closed words and the ids of the call": add "A call that ended before the request was sent is reported without any id."
2. "A token that can write more is refused and revoked": write "is refused, and its revocation is requested". The code does not wait for GitHub's answer.
3. Under "Also changed", add: "From this deploy on, a new web conversation with a connected repository also reads `merge-tool`. If the flag cannot be read, one warning with the workspace id is sent, at a limited rate, also while the flag is off."

## 5. Triggers of the earlier attestations

The 185 other files in `knowledge-base/legal/audits/` were searched by pattern for re-evaluation triggers. Those that could apply were read. Fourteen fire on the merge of PR #15098. They are answered here, and no outcome changes. The signed bodies stay as they are, and each gets a pointer in `later_review`.

| Audit | Trigger | Answer |
|---|---|---|
| `2026-10-counsel-review-4672.md` | `canonical.ts` and `grants.ts` change | One new error class and one new report word. What is hashed, stored and consumed does not change |
| `2026-10-29-approval-queue-b-canary-record.md` | a new emitter in `server/approval` | The added server lines were searched for `canonical_action`: none. No legal document changes. This does not extend that record beyond the canary |
| `2026-12-counsel-review-11534.md` | 1 | New texts for the agent when base, head or title cannot be used, and the name of the flag in one report. Nothing is refused less |
| `2026-12-counsel-review-14595.md` | 1 | The same. The workflow card and the start of a workflow do not change |
| `2026-12-counsel-review-14596.md` | 1 | Files under `server/approval/` change. Who can decide, and the decide route, do not |
| `2026-12-counsel-review-12668.md` | 1 | `scopeMismatch` gains a stricter rule for write requests that name a repository. `resolveCcGithubPushRegistration` can add a second tool. The shell's token and what a push sends do not change |
| `2026-11-counsel-review-12469.md` | "any write tool" | The tool reads no text of a repository's author beyond the list of open pull requests, and passes on only a number. With the flag off it is not offered. F5 holds the re-reading before a flag-on |
| `2026-12-counsel-review-14893-phase1.md` | 1 | By its letter, for new log lines, reports and a new token. The broker's refusals do not change |
| `2026-12-counsel-review-14892-pr1.md` | 1 | By its letter, on "adds a log field". What the broker forwards does not change |
| `2026-12-counsel-review-14892-pr4.md` | 1 | By its letter, on "logs more". The GraphQL check does not change |
| `2026-12-counsel-review-11637-pr14924.md` | 1 | What an approval event carries changes (section 2). The admission rule does not |
| `2026-12-counsel-review-11637-pr15038.md` | 2 | New carriers of the workspace id (section 2). The public texts say that server reports can hold it in some cases, and stay true |
| `2026-12-counsel-review-11637-pr3b2.md` | 1 | By its letter, for report fields under `server/approval/`. In the broker's folder only a comment changes |
| `2026-12-counsel-review-14436-repin.md` | 1 | By its letter, for files under `server/` and `infra/`. The pin, the recipe, the image and the licences do not change |

**Close, but not fired:**

- `2026-12-counsel-review-14597.md`, 3 and 4: `approved-push-runs.ts` gains a comment only, and the push's log line and end event gain no identifier.
- `2026-12-counsel-review-11637-pr3e.md`, 2, and `2026-12-counsel-review-11637-pr3c.md`, 1: a comment in the broker's folder, and `cc-dispatcher.ts` passes on whether the tool is there. No broker field, credential, admission or legal statement changes.
- `2026-12-counsel-review-14616.md`, 1: no browser file and no text it covers changes.
- `2026-11-18-dpia-rescreen-egress-credential-injector.md`, section 9: the chain does not change.

## 6. Notes that do not block the merge

- **N1.** If the server stops while the call waits for its token, the approval can be spent without an event. The PA-38 row still shows that it was used. It is item V1 in the comment of 2026-12-31 on #14893. Fix it before the flag is turned on.
- **N2.** The comment in `web-pull-request-tool.ts` cites PA-38 for "no id". The statement is in PA-2, amendment of 2026-12-26. Correct it with the next change to that file.
- **N3.** With the credential broker on, some of its texts say that the user opens the pull request. The ADR list holds this (F4).

## 7. Not verified

- CI on the final head, the flag values in Doppler and Flagsmith, and the state of the issues on the merge day (C3 to C5).
- A live event in Sentry, and a real pull request opened by this tool.
- `apps/web-platform/.env.example`.

**Overall: signed on the head named in `head_read`. The merge stays blocked until C1 to C5 hold.**
