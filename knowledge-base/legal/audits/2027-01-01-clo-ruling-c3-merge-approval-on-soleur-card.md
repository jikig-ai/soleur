---
title: "CLO ruling: condition C3, the first partner approves the merge on Soleur's card"
date: 2027-01-01
issue: 14893
related: [14928, 14935, 14926, 14596, 12668, 11637, 13980]
ruled_by: soleur:legal:clo
status: internal-v1
replaces: "Condition C3 of the sign-off of 2026-12-12, only for a partner who approves on the merge card (section 2)"
owner_decision: "2026-12-29: the first partner approves on Soleur's merge card"
measurements: "Phase 0 of #14893, 2027-01-01. Repeat after 2027-03-02, or earlier on the events in the triggers"
re_evaluation_triggers: "1. A repeated measurement gives another answer than section 4 relies on. OR 2. The merge card is to be used in a workspace with more than one member. OR 3. What the approval hash covers, the approval line or the event record changes. OR 4. #14935 is built, or closed without being built. OR 5. Counsel answers on evidence, liability or Q-1, or the Owner accepts a risk in writing. OR 6. A change reaches a partner's production branch without an approval. OR 7. Before the first partner uses the card: a full re-read."
---

# CLO ruling: condition C3, the first partner approves the merge on Soleur's card

**This is an internal position of the CLO agent. It is not legal advice, and counsel has not reviewed it.** Phase 3 of #14893 ships switched off
(flag `merge-tool`). This ruling turns nothing on for anyone.

## Ruling

| Step | Ruling |
|---|---|
| Building Phase 3 and merging it switched off | **Permitted** on the conditions of section 5, row 1 |
| Turning it on in a Jikigai workspace, and the trial | **Not yet.** Section 5, rows 2 and 3 |
| The first partner approves on the card | **Possible, not yet permitted.** Section 5, row 4 |

Until a partner meets row 4, the old condition C3 stays in force for that partner.

## 1. What C3 was, and where it comes from

**Source.** C3 was set on 2026-12-12 by the CLO agent, in
`knowledge-base/project/specs/archive/20261213-123015-feat-segment-b-icp-mvp-realignment/signoffs.md` (row 2026-12-12, "Pre-Partner #1 (C3-C4)"):

> GitHub branch protection requiring founder merge approval on partner's production branch

- It was a condition for keeping the line "You approve every change before it ships". The CMO had asked for the same a day earlier:
  "founder-approved merges on each partner repo before partner #1 touches production".
- It is repeated in the brand guide (control line), step 4 of `segment-b-takeover-offboarding.md`, the context of ADR-350, and the designer
  alignment pack. Step 4 also asks for a manual approval on the `production` environment. That is not in the sign-off.
- It was never recorded under `knowledge-base/legal/`. Other conditions named "C3" there belong to other reviews.

**The change.** The Owner decided on 2026-12-29 that the first partner approves on Soleur's merge card. The CPO and the CLO had recommended
GitHub. The CLO set the conditions the same day, in #14928 and its comment and in the plan of #14893. This file is their first dated record here.

**Not changed:** C1 and C2 (what the public line may say) and C4 (a written agreement without a silent emergency bypass).

## 2. What replaces it

> **C3, as replaced.** Soleur merges a change into the partner's production branch only after a person named in the agreement has approved that exact
> change on Soleur's merge card. GitHub forces every change to that branch through a pull request, and Soleur's App cannot bypass that. No workflow or
> connected service may be able to merge or release without the founder's approval. This is checked at onboarding and again as long as Soleur works on
> the repository.

1. **One of the two always applies.** Where the merge card is not available (GitHub plan, merge queue, rules missing or unreadable, more than one
   member, flag off), the old C3 applies: a required review on GitHub.
2. **The two exclude each other.** With a required review, GitHub answers `REVIEW_REQUIRED` and refuses the merge (measured). The card therefore
   needs zero required approvals. That number is set to zero only on the day the card is on for that partner, and goes back to one on the day it is
   switched off.
3. **GitHub no longer catches a fault in Soleur's approval step.** GitHub still insists on a pull request, but not on a person. That is the price of
   this decision, and the reason for sections 3 and 7.
4. **The manual approval on the `production` environment** may stay as a second step. This ruling does not require it.

## 3. Conditions for the first partner

"Operator" is the person at Jikigai who does the onboarding. "Again" means each time the event happens.

### On the partner's repository

| # | Condition | Who verifies | When |
|---|---|---|---|
| R1 | A pull request is required for the production branch, with zero required approvals. No force push, no deletion. "Allow auto-merge" is off | Soleur before each card and each merge; operator with the founder | Onboarding, then each merge |
| R2 | Soleur's App may not bypass the rules and has no admin rights | Soleur, as in R1; operator, in GitHub's settings | Onboarding, then each merge |
| R3 | A direct push, a force push and a file write with the App's token are each refused by GitHub | Operator; result recorded | Onboarding; again when the rules change |
| R4 | Production deploys only from the production branch | Founder states it, operator checks the hosting settings | Onboarding; again when hosting changes |
| R5 | Required checks are pinned to GitHub Actions. Soleur's App can write checks, so it could otherwise satisfy one itself | Operator | Onboarding; again when checks change |
| R6 | GitHub's own merge notification reaches the founder | Founder confirms one real message | Onboarding |
| R7 | The partner's GitHub plan offers these rules | Operator | Readiness assessment, before the agreement |

### In Soleur

| # | Condition | Who verifies | When |
|---|---|---|---|
| S1 | Only people named in the agreement are Owners. In this version the workspace has one member | Code (one member); operator (the name) | Onboarding; again when a member is added |
| S2 | A second sign-in factor for whoever approves. I found no such check in the web app today | CTO, by a test | Before the first partner |
| S3 | A recorded test that no other route of the agent can merge or release. It covers the start of a workflow: the customer App has `actions: write` | CTO; CLO reads the record | Before the first partner; again when a tool or an App permission is added |
| S4 | Soleur tells the founder promptly, and records it, if a change reaches the production branch without an approval in Soleur or the founder's own merge. Not built, and not in a phase of #14893 | CTO, by a live test | Before the first partner |

### On paper

| # | Condition | Who verifies | When |
|---|---|---|---|
| P1 | §2.2 of the partner agreement says who merges, after whose approval, and what applies to workflows and other services (text in #14928) | CLO agent; counsel if instructed | Before signature |
| P2 | Counsel's answers on evidence and on liability, or the Owner's written acceptance of each risk | Owner | Before signature |
| P3 | Counsel's answer to Q-1 of the memo of 2026-11-18. **It cannot be waived** | CLO agent records it | Before the credential broker, and so the card, is on for the partner |
| P4 | The full DPIA, and the live policies and terms with their mirrors | CLO agent | Before the partner's first use |
| P5 | The documents of section 1 and the public pages that place the approval on GitHub are amended; old rows are kept | CLO agent and CMO (#14928) | Pages: before the next applicant or partner reads them. Rest: before first use |

### CI and outside services

| # | Condition | Who verifies | When |
|---|---|---|---|
| X1 | The repository's default workflow permission is read-only, and Actions may not create or approve pull requests | Operator. The App can read the default with `administration: read` | Onboarding; again with X3 |
| X2 | No workflow can merge by itself (`contents: write` or `actions: write`). Each workflow with a secret is checked by hand for rights to merge or deploy | Operator with the founder | Onboarding; again with X3 |
| X3 | The hand check is repeated when a workflow with a secret is new or changed: before the next "Allow pushes" approval, **and before such a change is merged** | Operator | Each time |
| X4 | Keys that can merge or release exist only in the `production` environment, limited to the production branch. Outside services are checked too | Founder states it, operator checks | Onboarding; again when a service is added |

## 4. What the Phase 0 measurements change

Record: `knowledge-base/project/specs/feat-merge-only-approval/phase-0-measurements.md` (2027-01-01).

| Measured | Consequence |
|---|---|
| A workflow with `contents: write` merged its own pull request, and one with `actions: write` started another workflow, under the rules R1 asks for | **X1 and X3 stay conditions.** On 2026-12-29 I said that they become advice if GitHub blocks this. It does not |
| A direct push to the default branch by such a workflow was refused | R1 holds against that route |
| GitHub refuses a push that changes a workflow file, but **merges** a pull request that contains one | A person's pull request can bring in a workflow that merges by itself, through our card. So X3 covers the merge, and the card must say it (K1 below) |
| A branch with a merge queue still reads `CLEAN` | The queue is always read separately; a clean state alone never allows a merge |
| `current_user_can_bypass` is readable, the list of who may bypass a ruleset is not | For a ruleset, R2 rests on GitHub's answer `never`. Any other answer, or none, counts as a bypass. The operator also looks at the list in GitHub's settings |
| Classic protection is readable only with `administration: read` | 404 means no protection, 403 means unreadable. A 404 refuses, unless a ruleset gives the rule. A 403 always refuses |
| The name of a failing commit status is hidden | The record and the card may say that a check fails, never that all checks are listed |
| Not measured: rules set for a whole organisation, and the Free and Pro plans | R1, R2, R3 and X1 are measured on the partner's own repository. Our result does not stand in for it |

## 5. What blocks what

| Step | Blocked until |
|---|---|
| 1. Merging Phase 3, switched off | This file and the Article 30 amendment are in the pull request. K1 to K4 of section 6 are met and tested. The CLO agent has read the diff. `merge-tool` is read as off in dev and prd on the merge day. Nothing in section 3 blocks it |
| 2. Turning it on in any workspace | Phase 4 merged (event record, export, erasure, alerts). K5 of section 6. F1 to F5 of `2027-01-counsel-review-14893-phase2.md`. Before the first event row: the interest assessment, the DPIA addendum, the member notice delivered, and one recorded run of erasure and export |
| 3. The trial | The plan's rows "Phase 7's live test" and "The trial". It counts as evidence for the first partner only with the customer App, with R4 and R5 met |
| 4. The first partner | The plan's row "A customer", all of section 3, and a re-read of this ruling |

## 6. Conditions on the code

The plan already binds the repository id, pull request, head, base, method, card text version and check state, and refuses on a rule that is missing or
unreadable. In addition:

- **K1. The card names a change to workflow files** (`.github/workflows/`, `.github/actions/`). "Deployment" is not enough. Text: "This pull
  request changes automatic steps on GitHub (workflows). After the merge, they may be able to change, merge or release code without asking you."
- **K2. What the card warned about is part of what is approved.** Each notice shown goes into the approved action as a fixed code: workflow change,
  other author name, file list cut short, no automatic tests, skip marker. Otherwise the hash does not cover it, and the record cannot show that the
  founder was warned.
- **K3. Names, commit titles and file paths are not kept.** They are read from GitHub to build the card and are not written to the approval row, the
  event row, logs or Sentry. If the card is shown again, they are read again. The approved head commit fixes what they were.
- **K4. The approval line is `Soleur-Approval:`, a space and the row's random id, nothing else.** No link, and no workspace, user or conversation id. A test
  compares the whole title and message that Soleur sends.
- **K5. The person is told before approving**, on the card or in the delivered member notice: "If you approve, the merge commit will carry an approval
  number. It contains no name. Soleur cannot remove it later." The live test also records what GitHub itself adds to the commit, such as an author or
  co-author name. Phase 0 did not measure that.

## 7. What the evidence is

**The evidence is the database row, not the line in the merge commit.** Anyone who can write to the repository can type such a line. It only helps to
find the row.

| Record | Shows | Until |
|---|---|---|
| `approval_request` row: approval id, who decided and when, `shown_action_sha256` equal to `action_sha256` | That this account approved this exact action, and that its screen held the hash of the same action | Workspace life; the person's id is cleared on account deletion |
| The same row, `canonical_action` | What the action was, in readable form | 30 days after the approval is used |
| `agent_publish_event` row (Phase 4): approver, repository, commits, merge commit, check state, card text version | What was merged, on whose approval | 36 months; ids cleared on account deletion |

Limits, which nobody may gloss over in the agreement or in public:

- **The hash covers the approved action, not a picture of the screen.** It does not show that the person read or understood the card.
- **The hash is keyed.** Only Jikigai can recompute it, and only with the readable action. That text is removed after 30 days, and the event row does
  not hold every field of it (the base branch name, for example). From then on the event row carries the proof, and the hash is only a
  fingerprint.
- **Jikigai keeps the record itself.** It can be changed by a database administrator. It is not signed or time-stamped by a third party.
- **It proves an account, not a person.** S1 and S2 narrow that gap.
- **36 months may be shorter than the time in which a claim can be brought.** See section 9.

## 8. What the line in a permanent commit means for data protection

- **It is a pseudonymous identifier, so we treat it as personal data.** The id is random. Jikigai can link it to the approver while the row holds the
  user id. In a repository with one founder, others can guess who approved.
- **It leaves our control.** The commit sits in the partner's repository, at GitHub, in every clone and fork. In a public repository anyone can read
  it. Jikigai cannot remove it; only the repository's owner can, by rewriting its history.
- **Erasure on our side.** Account deletion clears the person's ids in the approval and event rows, or deletes the rows with a personal workspace that
  has no member left. Soleur's tables then no longer link the id to a person. Logs and Sentry can hold the id for up to 90 days more. What remains is
  called "de-linked", never "anonymous".
- **What we answer to an erasure request:** what we cleared, that the number stays in the commits, that we cannot remove it, and who can. We do not
  promise erasure in Git.
- **Basis:** legitimate interest, Art. 6(1)(f), as for the decision data in Processing Activity 38. The interest assessment owed before the first
  event row must name the line, the fact that it cannot be recalled, and the alternative of no line. I see that alternative as weaker: without the
  line, a partner cannot match a merge to our record.
- **Roles are open.** The partner decides about its repository. Whether Jikigai writes the line for the partner or for its own accountability follows
  the open role question in Processing Activities 2 and 38.
- **Commit authors' names** are read at GitHub only to see whether another name is present, and are not kept (K3).

## 9. What stays open

| Open point | Who | Needed before |
|---|---|---|
| **Q-1** (memo of 2026-11-18): secrecy of communications and the credential broker. The card works only in a session the broker admits, so the partner's card depends on it | Outside counsel | The first partner. Cannot be waived |
| **Evidence clause:** may the parties agree that Soleur's record proves the approval, what must the record meet, and are 36 months enough | Outside counsel, or the Owner's written acceptance | Signature |
| **Liability:** who bears a merge without approval, or of the wrong version, caused by a fault in Soleur; whether the cap in §8.2 of the draft holds for it | Outside counsel, or the Owner's written acceptance | Signature |
| Ask counsel on the last two, or accept the risk | Owner; not decided | Signature |
| What a partner uses if they are ready before the card is | Owner; section 2, point 1 gives the default | The first partner |
| A GitHub rule that stops CI from merging (#14935). Until then S4 is the main safeguard | CTO | Not a condition; it would ease X2 and X3 |
| Secret scan on the two other writes to the default branch (#14926), and more than one member (#14596) | CTO | Any customer; a workspace with several members |

## 10. What I did not verify

- The Phase 3 code: it does not exist yet. Section 7 rests on migrations 180 and 198 and on the plan for migration 217.
- GitHub's answers: I rely on the Phase 0 record and ran nothing myself.
- The second sign-in factor: I searched the web app for a check and found none. I did not look at the sign-in provider's settings.
- Any partner's repository, hosting or GitHub plan.
