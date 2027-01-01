---
title: CPO ruling on the texts that came out of the review of PR #15091
date: 2027-01-01
type: ruling
issue: 15006
---

# CPO ruling, review texts

By the CPO agent. It adds to `cpo-ruling.md`; where they differ, this one wins. The card's title and body do not change.

| # | Item | Decision |
|---|---|---|
| 1 | Agent text for `local_change` | Approved with a change: the CTO's sentence, a way out for the folder, a word on permissions. One test is a condition |
| 2 | Warm Concierge chat (V10) | Accepted as a residual under #14011, with three conditions |
| 3 | Runbook cells and "How to stop it" | Final texts below. Two gaps in V11 go back to the CTO |
| 4 | Every merge that fails while writing (V2) | Confirmed, with one changed agent sentence and a runbook row |

## 1. Agent text for `local_change`

Naming the folder is not enough: the user must also know what to do with it. Four edits to `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`; the rest stays word for word.

**1a. The first sentence becomes** (with a clean nested repository the old one is false, condition 3):

> When this copy was last checked, an unsaved local change, a folder that is a git repository of its own, or an unfinished git operation was in the way of newer saved work.

**1b. Directly after "Include deleted, untracked and git-ignored files.":**

> A changed file permission counts as an unsaved change, even if git is set to ignore it: `git -c core.fileMode=true status` shows it. Also name a folder that is a git repository of its own and that the saved work replaces or removes, even if nothing in it has changed: `git diff --raw HEAD refs/remotes/git-data/<current branch>` lists it with the old mode `160000`.

**1c. Directly after "... and say that discarding cannot be undone.":**

> If a folder that is a git repository of its own is in the way, offer to move everything in it, hidden files included, to a folder with another name, and to leave the empty folder in place.

**1d. In the sentence "If nobody recognises a change", "that was cut short" becomes:**

> that was cut short or failed

**Why "leave the empty folder in place".** Read in `deletionInTheWay`: a submodule path that is missing counts as deleted, and that is `local_change` again. So a user who moves the whole folder away would be stuck when the saved work has a file at that path.

**Condition (condition 4, end to end), before merge.** For the three gitlink rows of the CTO's table: content moved, empty folder left, new chat, saved work loaded, moved content complete, card gone. If a row fails, the words in 1c come back to me. I did not run this.

**The permission case needs its words.** With `core.fileMode=false` in the copy, a plain `git status` shows nothing, and the agent would say that it cannot tell.

## 2. Warm Concierge chat: accepted as a residual

**What the user meets:** the card says "ask in this chat", and an agent that was already running may not know the cause. No work is lost, and a new chat has the right text. A rushed restart of a live chat that skips the save would be worse. Conditions:

1. ADR-358 and ADR-348 say it in this form: "In a Concierge chat that was already open, the agent may not know why the card shows. A new chat does." The comment on #14011 names CPO condition 1.
2. The runbook gets this line, under the table of reasons:
   > **The user asked in the chat and the agent did not know?** The chat was open before the card's cause was found. Ask them to start a new chat and ask there.
3. Before `WORKTREE_CARRY_UNSAVED=true`, #14011 is fixed or comes back to me: copies then live longer, and so does a wrong answer. One user who reports it also brings it back.

## 3. Runbook

| Row | What happened | Who resolves it |
|---|---|---|
| `copy_behind`, `local_change` | Something in the copy is in the way: an unsaved change (also a deleted file or a changed file permission), an unfinished git operation, or a folder that is a git repository of its own | **The user**, with the agent: they decide about the files or the folder, then start a new chat. The agent can move the content of such a folder aside. If the end-of-turn save committed a file first, a new chat does not load the saved work: the way out is the rescue branch, as for copy_diverged. Nothing to do for us, unless they write |
| `copy_behind`, `undo_unknown` | The user took back a part of the saved work, or the branch's log is cut off or new, so we cannot tell. We do not load work that they may not want | **We do, after asking the user** if they took saved work back. A fresh copy brings all of it back, also the part they removed. Tell them so, then see "To get a fresh copy". Never edit the log |
| `store-catch-up-card-stays`, `reason=other_branch_behind` | The copy is up to date, but another branch of it is behind its saved version, or that branch and its saved version each have commits that the other lacks | Nothing at once. When the user starts a chat on that branch, it is brought up, or the next save there keeps both versions and the agent offers the merge. But the card tells them to wait for us, so if they write or it comes again after a day, tell them this, or see "To get a fresh copy" |

> ### How to stop it
>
> Use this if a session start loaded saved work that it should not have loaded. **We get no alert for that**: the event says `forwarded`, as for a good one. The sign is a user who writes that files changed or came back.
>
> **1. Stop it now. Owner only, in your own terminal; the command asks you to type `yes`.**
>
> ```bash
> bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd on
> ```
>
> No deploy is needed. After about half a minute no new chat starts, for any user, so nothing more is loaded. A message that is refused is not kept: the user sends it again later. A Concierge chat that is already open goes on. With a department leader, the next message is refused. Check that it works with the read-back in [Quiet window before the flip](git-data-luks-cutover-5274.md#quiet-window-before-the-flip-8211-cto-ruling-2026-10-19).
>
> **2. Help the user who wrote, before any deploy.** In their open Concierge chat, the agent finds the commit from before the load (`git log -g <branch>`) and writes down its id. A deploy replaces the copy, and that log is then gone. Work that came back is removed with a new commit, not with a reset: a reset holds in this copy only (#15102). Changes that were never committed or staged cannot be brought back. Say so plainly. Never repair a copy on the host.
>
> **3. Take the step out.** Revert the pull request (#15091) and let the release deploy both hosts. This deploy deletes unsaved changes, unless the copy is marked `backup-pending` or `WORKTREE_CARRY_UNSAVED` is `true`. So, in this order:
>
> - Ask each active tester to have their changes committed in a chat that is still open. Someone without an open Concierge chat cannot do that during the pause: ask them what they would lose. The owner then decides if the deploy can go ahead.
> - Wait until both hosts show `agent_sessions_live=0` in the read-back.
> - Deploy, and check that both hosts run the new version.
>
> **4. End the pause. Owner only.** While the store is on, the rules in "Quiet window before the flip" say when this is allowed. Then:
>
> ```bash
> bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd off
> ```
>
> Tell the testers that they can start chats again.
>
> **Do not use `GIT_DATA_STORE_ENABLED` for this.** It would also end every save.

### Back to the CTO, before this text is merged

1. **The `off` command is forbidden today in this case.** The quiet-window section says "Any other `off` with the flag true stays forbidden" and lists named causes. Taking out this step is not one. Without a new named cause the owner could start the pause and not end it. The CTO adds the cause and says when it is cleared.
2. **V11 pauses first and then asks testers to commit in an open chat.** The pause stops most of them from doing that. My text says so and leaves the deploy to the owner. If the CTO has a better order, only step 3 changes.

## 4. Merges that fail while writing: confirmed

The harm is the one I accepted for a killed merge: the whole version is in the saved work or on a rescue branch, the step does not try again on the broken copy, and the card's "wait for us" is true, because we are the ones who act. Conditions:

- Edit 1d, because after a restart of the process these files look like the user's own changes.
- The runbook row `merge` with a signal, `killed_merge_before` is replaced by:

| Line, `step` | Meaning | Action |
|---|---|---|
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | "To get a fresh copy", on the same day. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**. The whole version is in the saved work or on the rescue branch: tell the user, and offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |

**Flip:** if this is seen for more than one user in a month, I want the half-written files kept out of the end-of-turn commit, and the residual is no longer accepted.

**Not checked:** I ran no test or git command, did not read #14011 or the ADR texts, and could not read the flag script (a hook refused it). That it asks for a typed `yes` is from the quiet-window section.

## Addendum 2027-01-01

**Item 1, the command in 1b: approved.** `git diff --raw --ignore-submodules=none HEAD refs/remotes/git-data/<current branch>` replaces the command in 1b. Without the option the agent would find nothing and the user would be stuck. I read the shipped `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`: 1a to 1d are in it, and the other words are unchanged.

**Item 2, the condition of section 1: met.** I read the test "a repository of its own inside the copy, recorded in a commit (V1)". It has the three rows and the link row, and it checks the refusal, the load after the move, the complete moved content and the card. The lead reports that all four pass; I did not run them. In the third row the empty folder goes too. That is right, because the saved work has a file there. The words in 1c stay.

**Item 3, "How to stop it": final text, after V13.** It replaces the text in section 3, and closes the two points under "Back to the CTO". The CTO's note 13a goes into the quiet-window section as he wrote it.

> ### How to stop it
>
> Use this if a session start loaded saved work that it should not have loaded. **We get no alert for that**: the event says `forwarded`, as for a good one. The sign is a user who writes that files changed or came back.
>
> **1. Stop it now, and write to the testers in the same minutes.** Owner only, in your own terminal; the command asks you to type `yes`.
>
> ```bash
> bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd on
> ```
>
> No deploy is needed. After about half a minute no new chat starts, for any user, so nothing more is loaded. A message that is refused is not kept: the user sends it again later. With a department leader, the next message is refused. Check that the pause works with the read-back in [Quiet window before the flip](git-data-luks-cutover-5274.md#quiet-window-before-the-flip-8211-cto-ruling-2026-10-19).
>
> A Concierge chat goes on only while it is in use: it closes about 10 to 15 minutes after the last message, or 30 seconds after the user closes the page. So ask the active testers at once to keep the page open and to have their changes committed in that chat. Ask those without an open Concierge chat what they would lose: they cannot save during the pause.
>
> **2. Help the user who wrote, before any deploy.** In their open Concierge chat, the agent finds the commit from before the load (`git log -g <branch>`) and writes down its id. The deploy in step 3 replaces the copy, and that log is then gone. If they have no open chat, we cannot read the log during the pause: tell them, and count them in step 3. Work that came back is removed with a new commit, not with a reset: a reset holds in this copy only (#15102). Changes that were never committed or staged cannot be brought back. Say so plainly. Never repair a copy on the host.
>
> **3. Take the step out. Merging is the deploy, so merge last.** The release deploys both hosts and deletes unsaved changes, except in a copy that is marked `backup-pending`. In this order:
>
> 1. Prepare the revert of #15091, or a repair, and let its checks pass. Do not merge it yet. Hold every other merge that starts a release.
> 2. Count the testers who would lose changes. Someone who does not answer counts as a loss. This is N, together with the sessions that the cutover runbook counts ("Counting N").
> 3. Wait until the read-back is green for both hosts: the last two rows, at least 90 seconds apart, both show `new_sessions_paused=1` and `agent_sessions_live=0`. One row is too early, because a chat is saved just after it closes.
> 4. The owner types "deploy and accept the loss of N sessions", with the number. Then merge.
> 5. Check that the release is green and that both hosts run it.
>
> If `WORKTREE_CARRY_UNSAVED` is `true`, ask the CTO before step 3: the count and the questions to the testers are then different.
>
> **4. End the pause. Owner only.** It is allowed when the cause is cleared, as the note of 2027-01-01 (#15006) in "Quiet window before the flip" says. An agent can do the reads for you. If nothing was released, or if there is a data-integrity row since the pause began, the pause stays until the CTO has ruled. Before the command, the read-back is green once more, and the owner writes down the cause in their own words. Then:
>
> ```bash
> bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd off
> ```
>
> Confirm that the mirror `FLAG_NEW_SESSIONS_PAUSED` reads 0. Then tell the testers that they can start chats again, and who lost what. A new chat can still be refused now and then until the next deploy: they send the message again.
>
> **Do not use `GIT_DATA_STORE_ENABLED` for this.** It would also end every save.
