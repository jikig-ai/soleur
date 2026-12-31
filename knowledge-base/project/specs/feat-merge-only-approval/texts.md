---
title: Card, setting and message texts for merge-only approval
issue: 14893
status: draft
source: CLO ruling of 2026-12-29 on the third wireframe pass
---

# Texts for merge-only approval

Internal position of the CLO agent; the copywriter's and a human's approval are still needed before the live test. The plan's "Texts fixed by
the CLO" stays in force; where the two differ, this file is newer. Image numbers refer to
`knowledge-base/product/design/approvals/screenshots/`.

**Two problems to settle before Phase 7**

1. **The Phase 7 screens cannot promise "without asking".** This affects the setting's name, the "Allow pushes" card, the bar in image 48 and the false-alarm text. Replacements are in section 2.
2. **An "Allow pushes" approval from Phase 7 must not carry into Phase 8.** The Owner approved it while told that Soleur still asks. When the Owner confirms the new text, end every open approval of this kind. Add a Guard 1 row for it.

`{repo}` is the repository name and `{main}` its main branch.

## 1. Merge card possible or not

Heading: **Merging in {repo}**. It replaces the bullet "Some repositories must be merged on GitHub…".

| Case | Text |
|---|---|
| Possible | "Your agent can ask you to approve a merge on a card in Soleur. Soleur checks GitHub's settings again before each merge." |
| Setting must change | "Soleur can't show a merge card yet, because of a setting on GitHub: {sentence from section 8}. Until you change it, you merge on GitHub yourself. Pushing works either way." Link: "Open the settings on GitHub" |
| Plan does not offer it | "Soleur can't show a merge card here. It needs GitHub rules that protect your main branch, and GitHub offers them for private repositories only from its Pro or Team plan. You merge on GitHub yourself. Pushing works either way." |
| Can't tell | "Soleur can't tell whether a merge card is possible here, because it can't read GitHub's rules for this repository. Until it can, you merge on GitHub yourself. Pushing works either way." |
| Merge queue or required review (needed, because the old bullet goes) | "GitHub handles merging here, through a required review or a merge queue. You merge on GitHub. You don't need to change anything." |

Never suggest making a private repository public to get the rules.

## 2. Two versions of the confirmation

### Phase 7

**Name:** "Check agent pushes before they go out"

**Description:** "Soleur checks your agent's work for known kinds of passwords and keys before it goes to GitHub. Your agent still asks you before each push and each merge. Off by default."

> **Check agent pushes before they go out?**
>
> **What this does**
>
> - Soleur checks each push from your agent and refuses it if it finds a known kind of password or key.
> - Your agent pushes to a branch that Soleur names, and opens one pull request from it.
>
> **What still asks you**
>
> - Every push, and opening the pull request. We are testing the new checks, so the cards stay for now.
> - Every merge. Where a merge card isn't possible, you merge on GitHub yourself.
> - Sometimes one extra card, for example for a public repository, or after Soleur found a secret.
>
> **What happens later**
>
> - When the test is done, Soleur will ask whether your agent may push without a card each time. Nothing changes until you agree.

- "What Soleur refuses" stays as in image 50.
- "Before you turn it on" keeps the hosting, knowledge-base and turn-off bullets, plus section 1.
- Its fourth bullet becomes: "Text an agent reads can mislead it. Soleur does not look for personal data or private text."
- Button: "I understand — turn it on".

**Other Phase 7 screens**

| Place | Phase 7 text |
|---|---|
| "Allow pushes" card, first paragraph | "If you approve, this conversation may send work to its own branch. During the test, Soleur still asks you before each push. Soleur will not merge without asking you. This covers one branch and one pull request. A later pull request asks again." |
| Same card, public or unknown | Leave out "You will not see each push before it goes out." The rest of the red block stays. |
| Bar in image 48, last line | "Stop holds every push until you approve a new card. It does not remove what is already on GitHub." |
| False alarm | See section 6 |

### Phase 8: asked to confirm again

> **Your agent can now push without asking each time. Do you want that?**
>
> You turned on checks for agent pushes on {date}. Until now, Soleur also asked you before each push. If you agree, those cards stop.
>
> **What changes:** your agent sends work to its own branch and opens the pull request without a card each time. You will not see each push before it goes out.
>
> **What stays:** Soleur still checks each push for known kinds of passwords and keys. Your agent still needs your approval to merge.
>
> If you do nothing, Soleur keeps asking before each push.

- Show the full image 50 text below it, as corrected in section 7, before the button.
- Buttons: "Keep asking me" and "I understand — stop asking before each push". Nothing is preselected.

**Ruled by the CTO on 2026-12-29:** the checks go on for an Owner who has not confirmed, and every push keeps its card.

## 3. Refused: stopped or paused, and the setting no longer counts

**Correction to one way out.** "Give the Owner role back" does not work alone: if both people stay, the workspace has two members and pushes are still refused. For that case I offer something the reader can do.

**Title:** "This push was refused"

**First lines, both cases:** "Nothing was pushed. Pushes from this conversation were stopped earlier." After a secret: "Nothing was pushed. Pushes from this conversation are paused, because an earlier push may have contained a secret."

**A second member joined:**
> They can't start again now, because "Let agents push without asking" works only in a workspace with one member. This workspace has {n}.
>
> You can:
>
> 1. **Turn the setting off.** This applies to the whole workspace. Soleur then asks you before each push and no longer checks pushes for passwords or keys.
> 2. **Go back to one member.** Your agent can then try again. Soleur checks the work and then asks you on a card.

**The Owner who turned it on lost the role:**
> They can't start again now, because the person who turned on "Let agents push without asking" is no longer an Owner.
>
> You can:
>
> 1. **Turn the setting off.** (same text as above)
> 2. **Turn it off, then on again yourself.** This works only if you are the only member. Your agent can then try again. Soleur checks the work and then asks you on a card.

- **After a secret, add:** "If the secret is real, make a new one at the service it belongs to and turn the old one off first."
- **If GitHub blocked the push, add:** "GitHub may still block it."
- **Members see:** "This push was refused. Nothing was pushed. Ask a workspace Owner."
- **In Phase 7** use the Phase 7 name of the setting.

## 4. Image 44

| Text | Verdict |
|---|---|
| 02A | **Change the last sentence:** "Look at the change on GitHub first, or ask your agent how it tested it." There may be no preview, and Soleur does not check for one. |
| 02E3 | **Change:** "GitHub requires a review before pull request #218 can be merged. That is a normal step in this repository, and Soleur can't do it for you. Nothing was merged. Review it on GitHub, or ask the person who has to. Then merge it there." The reviewer may be someone else. |
| 02E7 | **Change the next step:** "In the repository's rules on GitHub, require a pull request for main and leave the number of required approvals at 0. Then ask me again, or merge it on GitHub yourself." With 1 approval the reader lands in 02E3. |
| 02E8 | **Change the last sentence:** "When its checks have passed, I can ask for your approval of the new version." The present text promises a card that may not come. |
| 02H | **Replace.** It guesses a cause, and the plan says "no invented reason". New: "You approved it, but GitHub did not merge it. Your approval can't be used again. Open the pull request on GitHub to see why, or ask your agent to look. A new try needs a new approval." Add the link. |
| 02K | **Add after the first sentence:** "If it was merged, the change may already be live." |
| Note 7 | **Make it general:** "Soleur can't read GitHub's rules for main, so it can't show you a merge card." The next step stays. |

## 5. Image 47

| Text | Verdict |
|---|---|
| 04C | **Change the end:** "The approval ends on 4 Jan at the latest." It can end sooner. |
| 04D | **Change:** title "You denied this request"; text "Nothing new was pushed. Anything pushed earlier is still on GitHub." The rest stays. A denial can follow earlier pushes. |
| 04E | Same correction to "Nothing was pushed", because it has the same fault. |
| 04F | **Approved with two changes.** "You stopped pushes" becomes "Pushes from this conversation were stopped". Add the missing reasons below. |

**Missing reasons for 04F**

- "This repository is now public."
- "Soleur can no longer tell whether this repository is private."
- "New or changed workflows can use secrets."
- "GitHub blocked an earlier push that may contain a secret. Soleur's new check found nothing. GitHub may still block the next push."

**04B:** replace the shield with the check mark by a neutral icon. It reads as "safe", which we never claim.

## 6. Image 49

**False alarm: yes, it should say so, in one sentence.** The Owner is giving up the check and should know the finding does not vanish.
> If you are sure it is not a secret, you can turn off "Let agents push without asking". This applies to the whole workspace: Soleur then asks you before each push in every conversation, and no longer checks pushes for passwords or keys. The next push card in this conversation will mention what was found.

**Phase 7 version:** use the Phase 7 name, and "Soleur then still asks you before each push, and no longer checks pushes for passwords or keys."

**Pause line in 06: change.** It is untrue once the setting is off.
> Pushing is paused for this conversation, on every branch. While the setting is on, it starts again only after a new check finds nothing and you then approve a card that allows pushes, even if this conversation did not need one before.

**06C: approved with two changes**

- Pause line: "Pushing is paused for this conversation, on every branch. Your agent needs your approval on a card to push again, and GitHub can still block it." This is true with the setting on or off, and does not suggest turning it off.
- If Soleur's check had not finished: "Soleur's check could not finish. GitHub's check found it, so GitHub did not accept the push."

## 7. Image 50

| Text | Verdict |
|---|---|
| "An agent's push straight to the main branch." | **Approved.** The push tool already refuses this in code (`rejectProtectedBranch`). For the broker it becomes true with Phase 1. The separate knowledge-base bullet must stay. |
| 07D | **Change** "Your agent still needs an Owner's approval to merge" to "Merging happens on GitHub." The merge card works only with one member. |
| 07E | **Same change.** Also end with "so your agent asks before each push" instead of "so every push asks for approval", because knowledge-base saves do not ask. |
| 07B, "Every merge an agent wants to make." | **Change:** "Every merge. Where a merge card isn't possible, you merge on GitHub yourself." |
| 07B, "What still asks you" | **Add:** "In a private repository, a push that Soleur's check could not finish." |
| 07B, once per pull request | **Add at the end:** "It asks again after 7 days." |

If the setting was on and stopped counting, the settings page needs its own line:

- "This no longer works, because the workspace now has {n} members."
- "This no longer works, because the person who turned it on is no longer an Owner."

## 8. The other GitHub cases

Frame: "I can't ask you to approve this merge. {Sentence} Nothing was merged. {Step} Then ask me again, or merge it on GitHub yourself."

| Case | Sentence | Step |
|---|---|---|
| Force pushes allowed | "In {repo}, GitHub allows the history of {main} to be overwritten (a force push)." | "In the repository's rules on GitHub, block force pushes for {main}." |
| Deletion allowed | "In {repo}, GitHub allows {main} to be deleted." | "In the repository's rules on GitHub, block deleting {main}." |
| App may bypass | "In {repo}, Soleur is allowed to skip GitHub's rules for {main}, so GitHub would not stop a mistake by Soleur." | "In the repository's rules on GitHub, remove Soleur from the bypass list." |
| "Allow auto-merge" on | "In {repo}, 'Allow auto-merge' is on, so a pull request could be merged without your approval in Soleur." | "Turn it off in the repository's settings on GitHub." |
| Plan does not offer the rules | "GitHub does not offer the rules Soleur needs for {repo} on its current plan." | No step. End with "Merge it on GitHub yourself." |

If several apply, list them all in one message, so the founder goes to GitHub once.

## What blocks what

- **Phase 3 texts:** sections 4 and 8.
- **Phase 6 texts:** sections 1 and 7, and the Phase 7 confirmation.
- **Phase 7 live test:** the other Phase 7 texts in section 2, and sections 3, 5 and 6.
- **Phase 8:** the second confirmation, ending Phase 7 approvals, and the CTO's answer on unconfirmed Owners.

## 9. Added after the CTO's security ruling (checked by the CLO on 2026-12-29)

"This does not merge anything" is replaced everywhere by "Soleur will not merge without asking you", because a workflow in the repository might
merge.

| Place | Text |
|---|---|
| "Allow pushes" card, a workflow can use secrets | "These workflows run your agent's code and can use passwords and keys. Depending on what those open, they could also merge or release your agent's work without asking you." |
| Push card, a workflow can merge | "Soleur asks before each push here, because the workflow {name} can change or merge code without asking you. This push may start it. If {name} does not need that right, ask your agent how to give it read-only access (`permissions: contents: read`)." If the right could not be read: "… because Soleur can't tell whether the workflow {name} can change or merge code without asking you." |
| Merge card, a workflow can merge | "The workflow {name} in this repository can also merge changes without your approval in Soleur." If the right could not be read: "may be able to merge". |
| Setting, hosting service, directly after the sentence about previews | "That service may run the pushed code with its own passwords and keys." |
| "Allow pushes" card, config file of an outside service | "The file {name} suggests that another service builds this repository. It may run your agent's code with its own passwords and keys, and may publish the result." |
| Merge card, nothing ran | "This repository has automatic workflows, but none ran for this version." The last sentence of 02A stays below it. |
| Merge card, skip marker from GitHub | "The latest commit asks GitHub to skip automatic tests, so they may not have run." |
| Merge card, another name | "Some commits carry a name other than Soleur Agent. Soleur did not check who wrote them." |
| Refused, skip marker | "Nothing was pushed. The commit message asks GitHub to skip automatic tests. Ask your agent to remove that and push again." |
| Refused, check not finished, public | "Nothing was pushed. Soleur could not finish checking this work, and anyone can read this repository." |
| Refused, check not finished, unknown visibility | "Nothing was pushed. Soleur could not finish checking this work, and anyone may be able to read this repository." |
| … too large | "Ask your agent to split it into smaller pushes." |
| … a file that cannot be read | "Ask your agent to leave {file} out and push the rest. If you are sure the file holds no passwords, keys or customer data, you can add it on GitHub yourself, on the branch {branch}." |
| … base not confirmed | "Ask your agent to fetch the main branch and try again." |
| … timeout | "Try again in a few minutes." |

**Older texts that change with these:**

- In the setting and on the "Allow pushes" card for a private repository, "Soleur does not check for this" becomes "Soleur can't reliably tell
  whether one is connected."
- 07B, "What Soleur refuses", gains: "In a public repository, or one Soleur can't identify as private, a push it could not finish checking."
- Phase 8, "What still asks you", gains: "Every push, in a repository where an automatic step on GitHub (a workflow) can change or merge code by
  itself." If Soleur already knows of one, before the button: "In {repo}, every push will still ask you, because the workflow {name} can change or
  merge code by itself."

## 10. Cases the fourth wireframe pass found without a text (checked by the CLO on 2026-12-29)

| Case | Text |
|---|---|
| Merge: the pull request is a draft | "Pull request #{n} is still marked as a draft, so GitHub won't merge it. Nothing was merged. Mark it as ready for review on GitHub, then ask me again." |
| Merge: auto-merge is switched on for the pull request | "Auto-merge is on for pull request #{n}, so GitHub could merge it without your approval in Soleur. Nothing was merged by Soleur. Turn auto-merge off on the pull request, then ask me again." |
| Push: the same | "Nothing was pushed. Auto-merge is on for pull request #{n}, so GitHub could merge this push without your approval in Soleur. Turn auto-merge off on the pull request, then ask your agent to push again." |
| Merge: state still unknown after the second read | "GitHub has not said yet whether pull request #{n} can be merged. Nothing was merged. Ask me again in a few minutes." |
| Merge: rules can't be read (note 7) | "Soleur can't read GitHub's rules for {main}, so it can't show you a merge card. Nothing was merged. Open the pull request on GitHub and merge it there." |
| Push card, private repository, check not finished | "Soleur could not finish checking this push for passwords and keys. {reason} If you approve, it goes to GitHub without a finished check. Look at the change first." Reasons: "It is too large." / "It contains a file that Soleur can't read. Your agent's message says which one." / "Soleur could not compare it with the main branch." / "The check took too long." |
| Push card after the setting was turned off | "Soleur stopped an earlier push in this conversation, because it may have contained a secret ({category}). This push may still contain it. Soleur no longer checks pushes for passwords or keys. Look at the change before you approve." |
| … GitHub blocked it | "GitHub blocked an earlier push in this conversation, because it may have contained a secret. This push may still contain it, and GitHub may block it again. Soleur no longer checks pushes for passwords or keys. Look at the change before you approve." |
| … public, or unknown visibility | Add "Anyone can read what is pushed." or "Anyone may be able to read what is pushed." |
| Private repository, stopped, check not finished | "Nothing was pushed. Pushes from this conversation are stopped. They can start again only after a finished check and your approval on a card. Soleur could not finish the check." Then one of the ways out of section 9. If none helps: "Or start a new conversation. The stop applies only to this one." |
| Private repository, paused after a secret, check not finished | "Nothing was pushed. Pushes from this conversation are paused, because an earlier push may have contained a secret. They can start again only after a finished check and your approval on a card. Soleur could not finish the check." Then one of the ways out. If none helps: "Or start a new conversation. The pause does not carry over to it, so first make sure the secret is out of this work. If it is real, make a new one at the service it belongs to and turn the old one off." |
| A commit contains `Soleur-Approval:` | "Nothing was pushed. A commit message contains 'Soleur-Approval:', which only Soleur may write. Ask your agent to remove it and push again." |
| Merge card, file list cut short | "This pull request changes more files than GitHub lists for Soleur. The notes about what it touches may be incomplete." |
| Merge card, pull request opened elsewhere | "This pull request was not opened in this conversation. Soleur may not have checked all of its work for passwords or keys." |
| Phase 7 setting, when it is on | "Soleur checks each push from your agent for known kinds of passwords and keys, and still asks you before it goes out. Turning this off ends the checks. Your agent keeps asking you before each push." |

**Rules for these texts:**

- `{file}` appears only in the conversation message, and only if the path passes the test of spec TR4. Otherwise write "a file in this work". It
  never goes on a card, because the approval record would keep it. Workflow names and the fixed names of config files may stay on cards.
- `{category}` is one of the spec's fixed categories. It is kept with the conversation's pause, not in the event row.
- The way out "start a new conversation" is shown to the Owner and is not given to the agent as an instruction.

**Changes to texts above:**

- **Several GitHub settings at once:** the auto-merge step becomes "Turn off 'Allow auto-merge' in the repository's settings on GitHub."
- **Section 1, setting must change:** "Soleur can't show a merge card yet, because of this repository's settings on GitHub. {sentences} Until this
  is changed, you merge on GitHub yourself. Pushing works either way."
- **"Allow pushes" card, workflows with secrets:** the heading "Code your agent writes will run in these workflows and could read their secrets."
  stays. The section 9 line becomes "Depending on what these workflows can reach, they could also merge or release your agent's work without
  asking you."
- **Same card in Phase 7, row "Covers":** "Pushes to this branch from this conversation, once Soleur has checked them, and opening one pull
  request from it into {main}. Soleur still asks you before each push and before the pull request opens."

**What blocks what:** the merge messages, the cut-short list and the settings items belong to Phase 3, the section 1 change to Phase 6, and the
rest to the Phase 7 live test.
