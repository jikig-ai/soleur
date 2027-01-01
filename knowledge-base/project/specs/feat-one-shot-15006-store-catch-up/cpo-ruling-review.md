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

## Fix round 1 (2027-01-01)

Head read: `724e141b4e`. The card's title and body do not change. "Old" is the text at that head. Where the CTO is still deciding, there is a variant for each answer; use one.

| # | Finding | Decision |
|---|---|---|
| 1 | AN7 | One clause, in other words than proposed |
| 2 | AN6 | "We know of none" is not acceptable. New sentence, also if the CTO fixes AN6 in code |
| 3a | UI7, `no_saved_version` | Text for both answers. I prefer that the code removes the card |
| 3b | UI8, `filter_config` | The copy can be up to date. Replacing it is no longer the first action |
| 3c | OB8, `fetch` | The reasons that are really sent, and a row for the host key |
| 3d | UI9, OB9, `merge` | Nothing written: do not replace the copy. Otherwise the user keeps their changes first |
| 4 | OB7, points 1 and 2 | A failed membership check never leads to the outage message |
| 5 | E1 | The proposed sentence, with the opposite case added |
| 6 | W1, W2, W5, W8 | Final texts after the CTO's ruling. They replace the variants in 3a and 3d, and 3b |
| 7 | Fix round 2 | One rule before a copy is replaced, and a shorter agent text. It replaces parts of item 6 |
| 8 | X9 | The exemption for a repository where a new submodule comes goes. It replaces lines of 7e |
| 9 | Y3, Y7, AN13, UI14 | A repository is moved as a whole folder; one that the sandbox holds goes to us. It takes back 8b |
| 10 | Y12 | No sentence for the agent. An issue with a daily check, and a runbook part |
| 11 | AN14, LH1, UI18, UI19, OB19, OB20 | The new folder is directly in the workspace folder. An alert in this PR, the notice by 2027-01-15. It replaces 10a and 10b |

### 1. AN7, `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`

Old:

```text
and that a new chat checks again.
```

New:

```text
and that a new chat checks again if the copy is then on a branch that has saved work.
```

Why not "a new chat on a branch that has saved work": a new chat does not choose a branch. It uses the one that the copy is on. The approved-text test in `workspace-storage-notice-dispatch.test.ts` changes with it. Step 2 of AN7 goes into ADR-358, as the reviewer says.

### 2. AN6, `WORKSPACE_STORAGE_PROMPT_DIRECTIVES.stale_workspace`

After an outage the sentence is false, and "wait for us" is a dead end: only the user can clear that file.

Old:

```text
If the user asks whether an unsaved change is in the way, say that we know of none and that they should wait for us.
```

New:

```text
If the user asks whether an unsaved change is in the way, say that this start did not find one, but that it may not have been able to look, and that they should wait for us. If an earlier answer named a file that is in the way, do not take it back: it can still be in the way, and the user can deal with it and then start a new chat.
```

It is true after an outage, after an unanswered membership check, and for the other causes. Use it also if the CTO keeps the cause in code: after the save in step 2 of AN7 the start is `current`, and the agent gets this same text while the file is still there. The same test changes with it.

### 3. `unsaved-copies-at-a-redeploy.md`

**3a. `no_saved_version`.** Old:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | The card is up, and the branch in use has no saved version | None: the card belongs to another branch. A chat on that branch checks again |
```

New, variant A, the code does not change:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | The card is up, and the branch in use has no saved version. The card belongs to another branch, or it is left from an outage or an unanswered membership check; then perhaps nothing is missing | Nothing at once. A chat on a branch with a saved version checks again. A card that is left from an outage also goes with the next clean save. The card tells the user to wait for us, so if they write, tell them this. Do not say that nothing is missing: this line does not show it. Do not replace the copy |
```

New, variant B, the step removes the card when the store has answered and no other saved work waits:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | A card was up, and the branch in use has no saved version. The store answered, so the step removes the card, unless other saved work is not loaded | None. If the card stays, a line `store-catch-up-card-stays` at the same time says why: use that row |
```

With variant B, in both `store-catch-up-card-stays` rows, "The copy is up to date, but" becomes "The copy is up to date, or its branch has no saved version, but".

I prefer variant B. The card says that we could not load the latest version, and here there is none to load. It must not remove a card when the store did not answer.

**3b. `filter_config`.**

Old:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, rewrites an address, or could not be read in time | **We do.** The card says to wait for us. A fresh copy does not have the setting: see "To get a fresh copy" |
```

New:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, rewrites an address, or could not be read in time. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Do not replace the copy at once: that deletes unsaved work. Read the line `step=config` of that time. If it has a `signal`, the config could not be read this once, and the next chat tries again. Otherwise the setting is there, and the card comes back until it is gone. Then look for a line `replication refused` from the end of the user's last chat. **If there is one**, the saves of this copy are refused too: a commit is not saved, and a fresh copy would delete it. The user's agent can remove the setting in the chat, if the user agrees; if that does not work, open an issue and leave the copy. **If there is none**, a fresh copy does not have the setting: see "To get a fresh copy" |
```

New here, not in the findings: an address rewrite also stops the saves (`assertNoUrlRewrite` in `git-data-replication.ts`). So "have the agent commit it", the first step of "To get a fresh copy", does not protect the work in that case.

**3c. `fetch`.** The row with `reason=copy_update_failed` stays.

Old:

```text
| `fetch`, with `store_unavailable` in Sentry or a `reason` of the outage | The store did not answer in time, or the membership check did not (`reason=other`) | The outage flow |
```

New:

```text
| `fetch`, with `reason` `store_offline`, `store_frozen`, `host_unreachable` or `other` | The store did not answer. `other` can also mean that the time ran out, or, with `errName=GitDataAuthorizationError`, that the membership check did not answer | The outage flow. With `errName=GitDataAuthorizationError` it is not an outage: send no outage message. The next chat tries again |
| `fetch`, and no `git-data-unavailable` event at that time | The host key of the store was refused | Follow the alert `git-data-host-key-pin-fault` |
```

**3d. `merge`, `broken_merge_before`.** Old:

```text
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | "To get a fresh copy", on the same day. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**. The whole version is in the saved work or on the rescue branch: tell the user, and offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New, variant A, the two states keep the step name `merge`. Three rows:

```text
| `merge`, with `errName=StepFailed` | The time ran out just before the merge. **Nothing was written** | None: the next chat tries again. **Do not replace the copy**: that deletes unsaved work for nothing |
| `merge`, with an `exitStatus` | The merge failed. Perhaps nothing was written, because another git process held a lock file. This line does not show which | **Do not replace the copy yet.** Ask the user on the same day to start a new chat, at least a minute later, and read its line. `broken_merge_before`: the next row. No new line and the card is gone: it is solved |
| `merge` with a `signal`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | **First ask the user, on the same day.** In a chat, their agent lists the unsaved changes and commits what is theirs. Only when they have answered: "To get a fresh copy", which deletes the rest. Without an answer, do not disconnect the repository. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New, variant B, the two states get a step name of their own:

- The lock file is reported as `git_lock_file`. In that row, "stayed for more than 2 s." becomes "stayed for more than 2 s, or appeared just before the merge. Nothing was written."
- The time limit gets a new name; the CTO chooses it. Its row is the first row of variant A with that name, without `errName`.
- `merge`, with or without a signal, and `broken_merge_before` share the third row of variant A. Its first cell is then "`merge`, `broken_merge_before`". The second row goes.

**Do not report the time limit as `local_changes`**, one of the two names that OB9 offers. The action of that row is a fresh copy, which is the mistake that we want to prevent. I prefer variant B: then the name alone tells on-call what to do.

If the CTO also widens the lock exception (UI9), the texts stay true: they say "can be half-written".

**3e. `local_changes`, the same mistake in another row.** One slow check leads to a fresh copy today, and nothing was written there either.

Old:

```text
| `local_changes` | The list of files to compare was too long or took too long. More than about 67,000 changed files cannot be loaded into an existing copy | "To get a fresh copy" |
```

New:

```text
| `local_changes` | The list of files to compare was too long or took too long. More than about 67,000 changed files cannot be loaded into an existing copy | None the first time: nothing was written, and the next chat tries again. If it comes again for the same user: "To get a fresh copy" |
```

### 4. `git-data-luks-cutover-5274.md`, outage flow, step 1

Who can get the outage message by mistake today: a tester whose session start failed on the membership check while storage was fine.

**4a. Point 2.**

Old:

```text
store, failed; Sentry `feature:git-data-authz op:write-deny` with `extra.reason=indeterminate`; the same check also
```

New:

```text
store, failed; Sentry `feature:git-data-authz` with `extra.reason=indeterminate`, `op:fetch-deny` at session
   start and `op:write-deny` at session end; the same check also
```

**4b. Point 1.**

Old:

```text
`phase=session_start` for `rescue heads fetch failed`, either phase for `authorization indeterminate`,
   `phase=session_end` for the rest). The lines themselves carry
   only a `count`, a workspace hash, or a longer `userIdHash` that never equals the step 2 value.
```

New:

```text
`phase=session_start` for `rescue heads fetch failed` and `store-catch-up`, either phase for
   `authorization indeterminate`, `phase=session_end` for the rest). The lines themselves carry
   only a `count`, a workspace hash, a longer `userIdHash` that never equals the step 2 value, or, for
   `store-catch-up`, a step, an error name and git's exit code or signal.
```

**4c. A new paragraph directly after the one that ends with "unless storage is also down for them."**

```text
   **A `store-catch-up` line counts here only with `step=fetch`.** With `errName=GitDataAuthorizationError` the
   membership check failed, not storage: drop that tester from the step 2 list. With another `errName` and
   `reason=other`, the line does not say what was slow. Send the message only if a second sign shows that storage was
   down at that time: any event with `store_offline`, `store_frozen` or `host_unreachable`, or a heartbeat that is
   not up (first read of step 5). Without such a sign, send no message: the card already tells the tester. For the
   other steps, go to "A session start that could not load the saved work".
```

Points 3 and 4 of OB7 (the Sentry README and the comment in `issue-alerts.tf`) were not put to me. The README needs the words of 4a too, because it also says who gets no outage message.

### 5. E1, `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`

Old:

```text
Include deleted, untracked and git-ignored files. A changed file permission
```

New:

```text
Include deleted, untracked and git-ignored files. Also name an unsaved file in a folder whose name the saved work uses for a file or a link, and an unsaved file whose name the saved work uses for a folder. A changed file permission
```

The second half is the opposite case: the user has an unsaved file `d`, and the saved work has `d/x`. I ran it with plain git in an empty test repository: git refuses the merge, for an untracked and for a staged `d`, and `git diff --name-only HEAD <saved>` lists only `d/x`. So the agent would miss that file in the same way. I did not run it through the step itself. The approved-text test changes with it.

### 6. After the CTO's ruling (W1, W2, W5, W8)

"Old" here is the worktree after items 1, 2 and 5. This item replaces the variants of 3a and 3d and the text of 3b. Variant B applies.

**6a. W1, `workspace-storage-notice.ts`.** Changed: the CTO's clause says what to look for, but not how to find it. The source lines:

Old:

```text
  "Include deleted, untracked and git-ignored files. Also name an unsaved file in a folder whose name the saved work " +
  "uses for a file or a link, and an unsaved file whose name the saved work uses for a folder. A changed file permission counts as an unsaved change, even if " +
  "git is set to ignore it: `git -c core.fileMode=true status` shows it. Also name a folder that is a git repository " +
  "of its own and that the saved work replaces or removes, even if nothing in it has changed: `git diff --raw --ignore-submodules=none " +
  "HEAD refs/remotes/git-data/<current branch>` lists it with the old mode `160000`. Also name an unfinished merge, rebase, cherry-pick, revert or " +
  "patch series. If that ref is missing, or you find nothing of this kind, say that you cannot tell what is in the " +
```

New:

```text
  "Include deleted, untracked and git-ignored files. Also name an unsaved file in a folder whose name the saved work " +
  "uses for a file or a link, a staged file in a folder whose name it uses for a git repository, and an unsaved file " +
  "whose name it uses for a folder. A changed file permission counts as an unsaved change, even if " +
  "git is set to ignore it: `git -c core.fileMode=true status` shows it. Also name a folder with a `.git` of its own " +
  "that is in the way, even if nothing in it has changed. To find it, run `git diff --raw --no-renames " +
  "--ignore-submodules=none HEAD refs/remotes/git-data/<current branch>` and look at each path with the new mode " +
  "`100644`, `100755` or `120000`. If a folder stands there, look for a `.git` in it and in every folder below it. If " +
  "the path lies in a git repository that already has a file there, that repository is in the way too. " +
  "Also name an unfinished merge, rebase, cherry-pick, revert or " +
  "patch series. If that ref is missing, or you find nothing of this kind, say that you cannot tell what is in the " +
```

And the way out:

Old:

```text
  "not load the saved work. Before anything is discarded, offer to keep a copy under another name, and say that " +
  "discarding cannot be undone. If a folder that is a git repository of its own is in the way, offer to move " +
  "everything in it, hidden files included, to a folder with another name, and to leave the empty folder in place. " +
```

New:

```text
  "not load the saved work. Before anything is discarded, offer to keep a copy under another name, outside any folder " +
  "that the saved work replaces, and say that " +
  "discarding cannot be undone. If a folder that is a git repository of its own is in the way, offer to move " +
  "everything in it, hidden files included, to a folder with another name, also outside any such folder, and to leave " +
  "the empty folder in place. A staged file that was moved away stays in the way until it is unstaged too. " +
```

What I tried with plain git 2.56.1 in new test repositories (not with 2.47.3, the version of the image):

- **The command needs `--no-renames`.** Without it, a folder that became a file with the same content is shown as one rename, and the agent does not see the new place.
- The `.git` can be exactly at the place (`d`) or below it (`d/sub`). In both, moving everything out and leaving the empty folder let the merge through, and the moved content was complete.
- **A move to a name inside the replaced folder (`d/sub2`) stays in the way.** So the text now says "outside".
- A recorded repository `d` with a file `x` of its own, while the saved work has `d/x`: git refuses. Without that file, git loads `d/x` into the folder and keeps its `.git`.

From reading the new `deletionInTheWay`: it also stops for a staged file where the saved work records a git repository, and for a staged file that is gone from the disk. Hence the clause "a staged file in a folder whose name it uses for a git repository" and the last sentence of the way out. "Or removes" is gone.

**6b. W2, row `git_lock_file`.** The CTO's facts are in it. Two things added: `.git` that cannot be written is not a stale file, and a full disk hits several users.

Old:

```text
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s. Another git process was at work, or one died and left it | None the first time: the next chat tries again. If it comes again for the same user, the file is stale: "To get a fresh copy" |
```

New:

```text
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s, or appeared just before the merge, or could not be created. Another git process was at work, or one died and left it, or git cannot write in the copy's `.git`. No file is half-written. Files of the saved version can already be there | None the first time: the next chat tries again, and normally finishes it. If it comes again for the same user, the file is stale or `.git` cannot be written: "To get a fresh copy". If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

**6c. W2, rows `checks_timeout` (new, directly above) and `merge`.**

Old:

```text
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | "To get a fresh copy", on the same day. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**. The whole version is in the saved work or on the rescue branch: tell the user, and offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New:

```text
| `checks_timeout` | The time for the checks ran out just before the merge. **Nothing was written** | None: the next chat tries again. **Do not replace the copy**: that deletes unsaved work for nothing |
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | **First ask the user, on the same day.** In a chat, their agent lists the unsaved changes and commits what is theirs. Only when they have answered: "To get a fresh copy", which deletes the rest. Without an answer, do not disconnect the repository. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

**6d. W5, row `no_saved_version`.** Variant B, with the clause for a store that has nothing for the workspace.

Old:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | The card is up, and the branch in use has no saved version | None: the card belongs to another branch. A chat on that branch checks again |
```

New:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | A card was up, and the branch in use has no saved version. If the store answered, the step removes the card, unless other saved work is not loaded | None. If the card stays, a line `store-catch-up-card-stays` at the same time says why: use that row. Without such a line, the store has nothing at all for this workspace, and the card goes with the next clean save: if the user writes, tell them this |
```

The two `store-catch-up-card-stays` rows:

Old:

```text
| `store-catch-up-card-stays`, `reason=rescue_branch` | The copy is up to date, but saved work that was set aside is still on a rescue branch | None: the agent offers the merge. The card goes with a later clean save, or when the branch is gone |
```

New:

```text
| `store-catch-up-card-stays`, `reason=rescue_branch` | The copy is up to date, or its branch has no saved version, but saved work that was set aside is still on a rescue branch | None: the agent offers the merge. The card goes with a later clean save, or when the branch is gone |
```

Old:

```text
| `store-catch-up-card-stays`, `reason=other_branch_behind` | The copy is up to date, but another branch of it is behind its saved version, or that branch and its saved version each have commits that the other lacks | Nothing at once. When the user starts a chat on that branch, it is brought up, or the next save there keeps both versions and the agent offers the merge. But the card tells them to wait for us, so if they write or it comes again after a day, tell them this, or see "To get a fresh copy" |
```

New:

```text
| `store-catch-up-card-stays`, `reason=other_branch_behind` | The copy is up to date, or its branch has no saved version, but another branch of it is behind its saved version, or that branch and its saved version each have commits that the other lacks | Nothing at once. When the user starts a chat on that branch, it is brought up, or the next save there keeps both versions and the agent offers the merge. But the card tells them to wait for us, so if they write or it comes again after a day, tell them this, or see "To get a fresh copy" |
```

**6e. W8, row `filter_config`.** The CTO's sentence, with three changes: a P1 issue, because this user cannot save; the reason not to disconnect; and what to tell the user.

Old:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, rewrites an address, or could not be read in time. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Do not replace the copy at once: that deletes unsaved work. Read the line `step=config` of that time. If it has a `signal`, the config could not be read this once, and the next chat tries again. Otherwise the setting is there, and the card comes back until it is gone. Then look for a line `replication refused` from the end of the user's last chat. **If there is one**, the saves of this copy are refused too: a commit is not saved, and a fresh copy would delete it. The user's agent can remove the setting in the chat, if the user agrees; if that does not work, open an issue and leave the copy. **If there is none**, a fresh copy does not have the setting: see "To get a fresh copy" |
```

New:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, rewrites an address, or could not be read in time. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Do not replace the copy at once: that deletes unsaved work. Read the line `step=config` of that time. If it has a `signal`, the config could not be read this once, and the next chat tries again. Otherwise the setting is there, and the card comes back until it is gone. Then look for a line `replication refused` from the end of the user's last chat. **If there is one**, the saves of this copy are refused too: a commit is not saved on our side. The user's agent cannot remove the setting: git's config file is read-only for it. Open a P1 issue and leave the copy. A deploy keeps it, because the refused save marked it `backup-pending`. **Do not disconnect the repository**: that would delete the unsaved work. Tell the user that new work is not saved on our side until we have solved it. **If there is none**, a fresh copy does not have the setting: see "To get a fresh copy" |
```

### 7. Fix round 2, head `56e6eb71c3`

"Old" is the worktree after item 6.

**7a. One rule in "To get a fresh copy" (UI11, UI12, OB12, TS3-1).** The coordinator's proposal, with one change: a save that succeeded is not accepted as proof, because nobody can see one.

Read in `git-data-replication.ts`: "git-data replication push complete" names the workspace by a hash, but it is an info line and does not leave the host. `git_data_replication_success=1` leaves the host, but it names no user or workspace, and comes at most once in 60 s. So the proof is the user's own look at their files, outside the copy.

What the rule cannot do: a deploy for another reason replaces the copy without asking, as today. That is why it says "on the same day".

Old:

```text
**To get a fresh copy.** The next chat in a fresh copy loads the saved work.

- While `WORKTREE_CARRY_UNSAVED` is absent or `false`, the next deploy starts a fresh copy, unless `backup-pending` keeps this one. It deletes unsaved changes with the old one. So
  first ask the user to save what they want to keep: a chat in which the agent commits it. If the histories differ, that save puts the other version on a rescue branch.
- While the setting is `true`, a copy with unsaved work is carried along, and the fault with it. The same way out: the user has the changes committed. The next deploy then finds the copy saved and
  deletes it.
- For a user who cannot wait for a deploy: the owner of the workspace can disconnect and reconnect the repository. The saved work stays in the store. **It deletes the copy with everything
  unsaved in it, for all members**, so only after the step above.
```

New:

```text
**To get a fresh copy.** The next chat in a fresh copy loads the saved work. Everything that is only in the old copy is deleted.

**First, whatever the reason: nobody disconnects the repository, or deploys in order to replace a copy, until each member with work in that copy has confirmed that they see what they
want to keep outside it**, in their repository on GitHub or in files on their own computer. Ask them on the same day: a deploy for another reason does not wait for the answer.

- Only their own look is proof. No line or event says that the save of one user worked: `git_data_replication_success=1` names nobody and comes at most once a minute. A missing error line
  proves nothing.
- A commit is only in this copy until the save at the end of that chat has worked. It also leaves out files that git ignores and folders that cannot be read: the user's agent lists both.
- If git cannot commit, for example because a lock file stays, the user copies the content out of the chat.
- Without the confirmation, open an issue and leave the copy.

Then there are two ways:

- **A deploy.** While `WORKTREE_CARRY_UNSAVED` is absent or `false`, the next one starts a fresh copy, unless `backup-pending` keeps this one. While the setting is `true`, a copy with unsaved work is
  carried along, and the fault with it, until it counts as saved.
- **The owner of the workspace disconnects and reconnects the repository**, for a user who cannot wait or a copy that `backup-pending` keeps. The saved work stays in the store. **It deletes the copy
  for all members**, and `backup-pending` does not stop it.
```

**7b. Row `filter_config` (OB11, OB12).** It now decides by `errName`. The search for `replication refused` is gone: a missing line proved nothing. So is the P1 issue: the rule asks for an issue when nobody confirms.

Old:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, rewrites an address, or could not be read in time. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Do not replace the copy at once: that deletes unsaved work. Read the line `step=config` of that time. If it has a `signal`, the config could not be read this once, and the next chat tries again. Otherwise the setting is there, and the card comes back until it is gone. Then look for a line `replication refused` from the end of the user's last chat. **If there is one**, the saves of this copy are refused too: a commit is not saved on our side. The user's agent cannot remove the setting: git's config file is read-only for it. Open a P1 issue and leave the copy. A deploy keeps it, because the refused save marked it `backup-pending`. **Do not disconnect the repository**: that would delete the unsaved work. Tell the user that new work is not saved on our side until we have solved it. **If there is none**, a fresh copy does not have the setting: see "To get a fresh copy" |
```

New:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, makes the copy sparse (`core.sparseCheckout`), rewrites an address, or could not be read. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Look for the line `step=config` of that time. With a `signal` or `errName=StepFailed`, the time ran out: nothing to do, the next chat tries again. With `errName=GitDataUrlRewriteError`, a hook or an address is there. Without such a line, a filter, a hook or the sparse setting is there. With anything else, git cannot read the config: open an issue. A setting stays, and the card with it, until the copy is replaced, because the user's agent cannot change git's config file: see "To get a fresh copy". With an address, the saves of this copy are refused too. So with `GitDataUrlRewriteError`, tell the user that new work is not saved on our side until then |
```

**7c. Rows `git_lock_file`, `local_changes`, `merge`.** What the rule says is gone from them.

Old:

```text
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s, or appeared just before the merge, or could not be created. Another git process was at work, or one died and left it, or git cannot write in the copy's `.git`. No file is half-written. Files of the saved version can already be there | None the first time: the next chat tries again, and normally finishes it. If it comes again for the same user, the file is stale or `.git` cannot be written: "To get a fresh copy". If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New:

```text
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s, or appeared just before the merge, or could not be created. Another git process was at work, or one died and left it, or git cannot write in the copy's `.git`. No file is half-written. Files of the saved version can already be there | None the first time: the next chat tries again, and normally finishes it. If it comes again for the same user: "To get a fresh copy". The agent cannot commit in this state. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

Old:

```text
| `local_changes` | The list of files to compare was too long or took too long. More than about 67,000 changed, new or deleted files cannot be loaded into an existing copy | None the first time: nothing was written, and the next chat tries again. If it comes again for the same user: "To get a fresh copy" |
```

New:

```text
| `local_changes` | The list of files to compare was too long or took too long, or, with `errno=EACCES`, a folder in the copy cannot be read. More than about 110,000 changed, new or deleted files cannot be loaded into an existing copy | None the first time: nothing was written, and the next chat tries again. With `EACCES`, the user's agent makes the folder readable, then a new chat. If it comes again for the same user: "To get a fresh copy" |
```

Old:

```text
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | **First ask the user, on the same day.** In a chat, their agent lists the unsaved changes and commits what is theirs. Only when they have answered: "To get a fresh copy", which deletes the rest. Without an answer, do not disconnect the repository. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New:

```text
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | "To get a fresh copy". Half-written files are not the user's work and need no copy. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

**7d. Row `no_saved_version` (OB14, UI13, FA2), and a new row `other_branches` directly above "any other".**

Old:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | A card was up, and the branch in use has no saved version. If the store answered, the step removes the card, unless other saved work is not loaded | None. If the card stays, a line `store-catch-up-card-stays` at the same time says why: use that row. Without such a line, the store has nothing at all for this workspace, and the card goes with the next clean save: if the user writes, tell them this |
```

New:

```text
| `store-catch-up-not-compared`, `reason=no_saved_version` | A card was up, and the branch in use has no saved version. If the store answered, the step removes the card, unless another branch of this copy is behind its saved version, or a rescue branch is in it. Saved work on a branch that this copy does not have stays in the store and does not keep the card | None. If the card stays, a line `store-catch-up-card-stays` or `step=other_branches` of the same time says why: use that row. Without either, the store has no repository for this workspace yet, and the card goes with the next clean save: if the user writes, tell them this |
```

Old:

```text
| any other | A git command or a file failed | An issue with the step, `errName` and the exit code |
```

New:

```text
| `other_branches` | The check if an earlier card can go failed or took too long, so the card stays | None: the next chat checks again |
| any other | A git command or a file failed | An issue with the step, `errName` and the exit code |
```

The reviewers' words for the same point in ADR-358 and in the header of `git-data-markers.ts` (UI13, FA2) are fine.

**7e. Agent text, `WORKSPACE_LOCAL_CHANGE_DIRECTIVE` (AN8 to AN11).** Amended after the CTO's ruling (X1 to X3). 2,339 characters instead of 2,478 for this part. It starts from the list of paths, and no longer from kinds of files. The source lines:

Old:

```text
  "When this copy was last checked, an unsaved local change, a folder that is a git repository of its own, or an " +
  "unfinished git operation was in the way of newer saved work. The saved work was not loaded and nothing was changed. If the user asks, say so and name the files " +
  "that have an unsaved change and also differ between `HEAD` and `refs/remotes/git-data/<current branch>`. " +
  "Include deleted, untracked and git-ignored files. Also name an unsaved file in a folder whose name the saved work " +
  "uses for a file or a link, a staged file in a folder whose name it uses for a git repository, and an unsaved file " +
  "whose name it uses for a folder. A changed file permission counts as an unsaved change, even if " +
  "git is set to ignore it: `git -c core.fileMode=true status` shows it. Also name a folder with a `.git` of its own " +
  "that is in the way, even if nothing in it has changed. To find it, run `git diff --raw --no-renames " +
  "--ignore-submodules=none HEAD refs/remotes/git-data/<current branch>` and look at each path with the new mode " +
  "`100644`, `100755` or `120000`. If a folder stands there, look for a `.git` in it and in every folder below it. If " +
  "the path lies in a git repository that already has a file there, that repository is in the way too. " +
  "Also name an unfinished merge, rebase, cherry-pick, revert or " +
  "patch series. If that ref is missing, or you find nothing of this kind, say that you cannot tell what is in the " +
  "way now, and that a new chat checks again if the copy is then on a branch that has saved work. In a shared " +
  "workspace the change may be a teammate's: say so, and " +
  "ask the user to check with them before anything is discarded. If nobody recognises a change, say that an update " +
  "of ours that was cut short or failed can also leave such files. Only look: do not commit, stash, reset, move or delete " +
  "the files, and do not continue or abort an unfinished operation, unless the user says so. Committing them does " +
  "not load the saved work. Before anything is discarded, offer to keep a copy under another name, outside any folder " +
  "that the saved work replaces, and say that " +
  "discarding cannot be undone. If a folder that is a git repository of its own is in the way, offer to move " +
  "everything in it, hidden files included, to a folder with another name, also outside any such folder, and to leave " +
  "the empty folder in place. A staged file that was moved away stays in the way until it is unstaged too. " +
  "Once the user has dealt with what is in the way, tell them to start a new chat, " +
```

New:

```text
  "When this copy was last checked, something in it was in the way of newer saved work: an unsaved change, a folder " +
  "with a `.git` of its own, or an unfinished git operation. The saved work was not loaded and nothing was changed. " +
  "If the user asks, say so and name what is in the way. `git diff --raw --no-renames --ignore-submodules=none HEAD " +
  "refs/remotes/git-data/<current branch>` lists the paths that the saved work changes or deletes. In the way are: a " +
  "file or a link at such a path, or in the place of a folder above it, that is changed, deleted or not in `HEAD`, also if git ignores it (a " +
  "changed permission counts: `git -c core.fileMode=true status` shows it); where a folder stands at a path with the " +
  "new mode `100644`, `100755` or `120000`, everything in it that is not in `HEAD`, at any depth, also a `.git`; the " +
  "same where only the new mode is `160000`, unless that folder has a `.git` directly in it; anything staged at, below " +
  "or above such a path that the saved work does not have in the same form, also if it is gone from the disk; and an " +
  "unfinished merge, rebase, " +
  "cherry-pick, revert or patch series. If that ref is missing, or you find nothing of this kind, say that you cannot " +
  "tell what is in the way now, and that a new chat checks again if the copy is then on a branch that has saved work. " +
  "In a shared workspace the change may be a teammate's: say so, and ask the user to check with them before anything " +
  "is discarded. If nobody recognises a change, say that an update of ours that was cut short or failed can also leave " +
  "such files. Only look: do not commit, stash, reset, move or delete the files, and do not continue or abort an " +
  "unfinished operation, unless the user says so. Committing them does not load the saved work. If the user wants a " +
  "file out of the way, first copy it to a new folder outside every listed path, and also its staged version " +
  "(`git show :<path>`), which can differ or be the only one. Then unstage it, and put it back as it is in `HEAD`, " +
  "permission included, or delete it if `HEAD` does not have it. Say before that this cannot be undone. A folder with a " +
  "`.git` of its own is not copied: move everything in it, hidden files included, to such a new folder, leave the empty " +
  "folder in place, and unstage it if it is staged. " +
  "Once the user has dealt with what is in the way, tell them to start a new chat, " +
```

- AN8: the staged version is copied first. AN9: only the file is in the way there, not the repository around it. AN10: a staged repository is unstaged too. AN11: "everything in it that is not in `HEAD`" includes a pipe.
- New: a file that `HEAD` has goes back to its version in `HEAD`. The old text let the agent move it away, and a file that is missing is in the way again if the saved work changes it.

- CTO, point 1: the clause on the mode `160000`. "Only the new mode" means that the path was no submodule before. Point 2: covered by "a file or a link at such a path, or in the place of a folder above it", also for a removed repository, because the list has it. Point 3: "in the same form". Point 4: left out. There the agent says that it cannot tell, which is true.

**Tried.** I coded one literal reading of this text and ran it against the real step with the CTO's patch, in a copy outside the worktree, with git 2.56.1: the 24 shapes of the agent-native seat, six of mine, and 20 more for this ruling (15 of them the CTO's).

- 47 of the 50 stopped as `local_change`, and after one pass of the way out they loaded and the card went. Files were kept, both versions if they differed. A pipe has no content to keep.
- One loads at once, as it should: a repository where a new submodule comes.
- Two stay. 10,001 empty folders: point 4. A staged repository that only the index has and that `.gitmodules` tells git to ignore: my script looked with `git diff --cached`, which hides it; `git status` shows it. I left that out too, because it is very rare.
- One file too many can be named: a staged file that the saved work has in the same form and `HEAD` does not. It is copied and then loaded again, so nothing is lost.

**The two runbook edits of the CTO are confirmed.** They are in the New blocks of 7b and 7c: the sparse setting in both places of the row `filter_config`, and 110,000 in `local_changes`.

### 8. After X9: any `.git` where a new submodule comes

"Old" is the worktree with item 7 in it. It replaces these lines of 7e.

**8a. Agent text, `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`.** The exemption goes.

Old:

```text
  "new mode `100644`, `100755` or `120000`, everything in it that is not in `HEAD`, at any depth, also a `.git`; the " +
  "same where only the new mode is `160000`, unless that folder has a `.git` directly in it; anything staged at, below " +
```

New:

```text
  "new mode `100644`, `100755` or `120000`, or where only the new mode is `160000`, everything in it that is not in " +
  "`HEAD`, at any depth, also a `.git`; anything staged at, below " +
```

**8b. The way out.** The words on moving a repository aside cover the case: everything out, the empty folder stays. New is only that it can go back.

Old:

```text
  "`.git` of its own is not copied: move everything in it, hidden files included, to such a new folder, leave the empty " +
  "folder in place, and unstage it if it is staged. " +
```

New:

```text
  "`.git` of its own is not copied: move everything in it, hidden files included, to such a new folder, leave the empty " +
  "folder in place, and unstage it if it is staged. If that folder is exactly a path with the new mode `160000`, tell " +
  "the user that its content can go back once the saved work is loaded, and has to come out again if `git status` then " +
  "fails. " +
```

- "Has to come out again if `git status` then fails": I put a broken `.git` back (only a `HEAD`, an empty folder, and a file that leads nowhere). Each time `git status` failed in the whole copy, which is what X9 prevents.
- "Exactly a path": a repository deeper in that folder must not go back. git would not show it there, and no save could take it.

**8c. Runbook `unsaved-copies-at-a-redeploy.md`: no change.** No row says or implies the exemption. The row `local_change` speaks of "a folder that is a git repository of its own", and that the agent can move its content aside. Both stay true.

**Tried.** The same literal reading against the X9 code (`cto-fix3/new.ts`), git 2.56.1, 56 shapes: 53 stopped, and loaded after one pass of the way out. Two stay, the same as in 7e. One loads at once, as it should: a submodule that only moves to another commit. A good repository that was put back: `git status` works, and the next start is `current`.

### 9. After Y3 and Y7

"Old" is the worktree with items 7 and 8 in it, and with the CLO's E41. This item takes back 8b.

**Decision: "the agent cannot move it, write to us" is good enough for this merge, with three conditions.** After Y3 it is left only for a repository directly in the workspace folder that is broken, or whose place the saved work gives to a file or a link, and perhaps for a protected file there. That is rare, and nothing is lost. But it is a dead end for the user without us, so:

1. The text gives an address. "Write to us" alone is no way out. `hello@soleur.ai` is the one that the app already shows.
2. We answer on the same day, and the work inside that repository is safe before the copy is replaced. Both are in 9b.
3. One issue before the merge: a way on our side to move such a folder aside when the user asks for it, outside the agent's sandbox. **Flip:** the second user who writes about this. Then it is built, and the residual is no longer accepted.

**9a. Agent text, `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`.** The CTO's clauses 1 to 5, and AN13. Three places; 421 characters more in all.

Old:

```text
  "`HEAD`, at any depth, also a `.git`; anything staged at, below " +
```

New:

```text
  "`HEAD`, at any depth, also a `.git` (not at `160000` if that folder itself is a working git repository: its `.git` " +
  "is a real folder, and `git -C <folder> --git-dir=.git status` succeeds); anything staged at, below " +
```

Old:

```text
  "`.git` of its own is not copied: move everything in it, hidden files included, to such a new folder, leave the empty " +
  "folder in place, and unstage it if it is staged. If that folder is exactly a path with the new mode `160000`, tell " +
  "the user that its content can go back once the saved work is loaded, and has to come out again if `git status` then " +
  "fails. " +
```

New:

```text
  "`.git` of its own is not copied: move the whole folder, not its contents piece by piece, into a new folder outside " +
  "every listed path, make an empty folder in its old place, and unstage it if it is staged. If a move or a change " +
  "fails with `Device or resource busy` or `Read-only file system`, your sandbox does not allow it, for example for a " +
  "repository directly in the workspace folder: leave it whole, delete nothing in it, and tell the user to write to " +
  "hello@soleur.ai and to name that path. Tell the user the path of every new folder, because the next chat does not " +
  "know it. " +
```

Old:

```text
  "saved or backed up, and do not say where their changes are kept.";
```

New:

```text
  "saved or backed up. Apart from the path of a new folder that you made, do not say where their changes are kept.";
```

- `--git-dir=.git` is needed in the check. Without it git goes up to the workspace when the `.git` is broken, and the check succeeds there. A `.git` that is a file or a link still stops the step, hence "a real folder".
- "Into a new folder": a repository that is moved to a new name directly in the workspace folder could not be moved again.
- The last sentence could be read as forbidding the path (AN13). Now it cannot.
- The clause on the sandbox names both error texts and "a change", because a protected file can fail in the same way. That part is inferred (AN12), not run.

**9b. Runbook, row `local_change`, and one point in "To get a fresh copy".**

Old:

```text
| `copy_behind` | `local_change` | Something in the copy is in the way: an unsaved change (also a deleted file or a changed file permission), an unfinished git operation, or a folder that is a git repository of its own | **The user**, with the agent: they decide about the files or the folder, then start a new chat. The agent can move the content of such a folder aside. If the end-of-turn save committed a file first, a new chat does not load the saved work: the way out is the rescue branch, as for copy_diverged. Nothing to do for us, unless they write |
```

New:

```text
| `copy_behind` | `local_change` | Something in the copy is in the way: an unsaved change (also a deleted file or a changed file permission), an unfinished git operation, or a folder that is a git repository of its own | **The user**, with the agent: they decide about the files or the folder, then start a new chat. The agent can move such a folder aside, unless it lies directly in the workspace folder: its sandbox does not allow that, and some protected files there can have the same problem. Then it tells the user to write to hello@soleur.ai. **Answer on the same day**, because this user cannot clear the card alone: see "To get a fresh copy", also for the work inside that repository. If the end-of-turn save committed a file first, a new chat does not load the saved work: the way out is the rescue branch, as for copy_diverged. Nothing to do for us, unless they write |
```

"To get a fresh copy" did not fit this user: it speaks of a commit in the copy, and such a commit does not take along what is inside a repository of its own. One point more, directly above "Without the confirmation". The rule itself and E41 do not change: nobody replaces the copy before the members confirm, and it never holds up a deletion request.

Old:

```text
- Without the confirmation, open an issue, without a user or workspace id, and leave the copy.
```

New:

```text
- A git repository inside the copy is in no save: its commits, branches and unsaved files are only there. The user's agent commits what is unsaved in it. Then it pushes every branch to that
  repository's own remote, or writes them into one file with `git bundle create <file> --all`, which the user keeps outside the copy like any other file. If git cannot read the repository, its
  files are copied.
- Without the confirmation, open an issue, without a user or workspace id, and leave the copy.
```

**9c. Runbook, row `no_branch` (UI14).** The seat's point, without "or it comes again after a day": this line names no user, so we could not tell anyone.

Old:

```text
| `store-catch-up-not-compared`, `reason=no_branch` | The copy is not on a branch, or the branch has no commit, so this step cannot help it | None. It works again when the user's agent checks out a branch |
```

New:

```text
| `store-catch-up-not-compared`, `reason=no_branch` | The copy is not on a branch, or the branch has no commit, so this step cannot help it. A card that is up stays | Nothing at once. It works again when the user's agent checks out a branch and the user then starts a new chat. But a card tells them to wait for us, so if they write, tell them this. Commits that are on no branch first get a branch of their own |
```

**9d. Runbook, the three rows of Y7.7.** `git_lock_file`: confirmed word for word.

Old:

```text
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s, or appeared just before the merge, or could not be created. Another git process was at work, or one died and left it, or git cannot write in the copy's `.git`. No file is half-written. Files of the saved version can already be there | None the first time: the next chat tries again, and normally finishes it. If it comes again for the same user: "To get a fresh copy". The agent cannot commit in this state. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New:

```text
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s, or appeared just before the merge, or could not be created. Another git process was at work, or one died and left it, or git cannot write in the copy's `.git`. No file is half-written, unless the process was stopped during a merge. Files of the saved version can already be there | None the first time: the next chat tries again, and normally finishes it. If it comes again for the same user: "To get a fresh copy". The agent cannot commit in this state. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

`merge`, `broken_merge_before`: reworded and put first, because it decides if the rest of the row applies. Added from OB16: the card stays even after the repair, because the step remembers the failed merge.

Old:

```text
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | "To get a fresh copy". Half-written files are not the user's work and need no copy. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

New:

```text
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | With `exitStatus=128`, first let the user's agent run `git status`. If that fails on a submodule, nothing was written, and the rest of this row does not apply: the `.git` of that folder is broken. The agent repairs it or moves the folder aside, as in the row `local_change`. The card stays until the app restarts or the copy is replaced. In every other case: "To get a fresh copy". Half-written files are not the user's work and need no copy. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
```

`filter_config`: confirmed, and the same words where the row explains a missing line.

Old:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, makes the copy sparse (`core.sparseCheckout`), rewrites an address, or could not be read. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Look for the line `step=config` of that time. With a `signal` or `errName=StepFailed`, the time ran out: nothing to do, the next chat tries again. With `errName=GitDataUrlRewriteError`, a hook or an address is there. Without such a line, a filter, a hook or the sparse setting is there. With anything else, git cannot read the config: open an issue. A setting stays, and the card with it, until the copy is replaced, because the user's agent cannot change git's config file: see "To get a fresh copy". With an address, the saves of this copy are refused too. So with `GitDataUrlRewriteError`, tell the user that new work is not saved on our side until then |
```

New:

```text
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, has merge options for a branch with `=` in its name, makes the copy sparse (`core.sparseCheckout`), rewrites an address, or could not be read. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Look for the line `step=config` of that time. With a `signal` or `errName=StepFailed`, the time ran out: nothing to do, the next chat tries again. With `errName=GitDataUrlRewriteError`, a hook or an address is there. Without such a line, a filter, a hook, such merge options or the sparse setting is there. With anything else, git cannot read the config: open an issue. A setting stays, and the card with it, until the copy is replaced, because the user's agent cannot change git's config file: see "To get a fresh copy". With an address, the saves of this copy are refused too. So with `GitDataUrlRewriteError`, tell the user that new work is not saved on our side until then |
```

**Tried.** The same literal reading against the code of Y1 to Y3, git 2.56.1, 61 shapes, now with the whole folder moved: 53 stopped, and loaded after one pass of the way out. Seven load at once, as they should, five of them with a working repository where a new submodule comes. One stays, the one that `.gitmodules` hides (7e). In all 11 shapes with a `.git` at such a place, the check in the text gave the same answer as the code. This ran without a sandbox, so "busy" is the CTO's run, not mine. A bundle file with `--all` gave back both branches of a small repository. Of the stashes it should hold only the newest (not run). That the agent can commit inside such a repository in its sandbox was not run either.

### 10. New files that the automatic commit leaves out (Y12)

**Decision: no sentence for the agent in this PR. An issue with an automatic check, and a runbook part that says what to do. The one line in the runbook is not enough.**

**Why no sentence.** `workspace-storage-notice.ts` is the wrong place: its text is there only with a card or a rescue branch. Here there is mostly neither, so the user who needs the sentence would not get it. The only place that always works is the prompt of every chat of every user, for a state that we have not seen once. And with a wrong reading of that sentence, an agent could commit the other repository, which is what the CLO stopped.

**Why the line is not enough.** For a leftover `.git` directly in `knowledge-base/` this PR makes something worse: new notes were saved before, and now they are not. The user sees nothing, and the next deploy can delete them. The warning pages nobody, so today nobody would act on it. I accept that for this merge, because publishing a repository cannot be taken back, and because the files stay where they are until a deploy. I do not accept that we learn of it by chance.

**10a. The issue. File it before the merge.** Enrol it in the daily follow-through sweeper, with a script that reads Sentry for `feature:session-sync op:kb-sync.other-repository-left-out`.

```text
New files in `knowledge-base/` are in no automatic save if their folder has a `.git` of its own (Y12 in `cto-ruling-fix-round-3.md`, PR #15091). We get a warning. The user and the agent get nothing, and a deploy can delete the files.

Check every day for 30 days after the release: the number of users with `op:kb-sync.other-repository-left-out`.
- The first user: write to them on the same day, as the runbook `unsaved-copies-at-a-redeploy.md` says.
- The second user, or the same user again after a week: build the notice. The user sees in the chat that new files in this folder are not saved, and the agent knows it too, with or without the stale-work card.
- Nobody in 30 days: close.

Before `WORKTREE_CARRY_UNSAVED=true`, look again.

Ref #15006
```

**10b. Runbook `unsaved-copies-at-a-redeploy.md`.** The line that is there stays. This part is new.

Old:

```text
Never remove a lock file, edit a branch's log or change a copy's config on the host.
```

New:

```text
Never remove a lock file, edit a branch's log or change a copy's config on the host.

**The warning `kb-sync.other-repository-left-out`** (Sentry, `feature:session-sync`). It is not about the card. A folder of this user in `knowledge-base/`, or `knowledge-base/` itself, has a `.git` of its own.
New files below it are in no automatic save. Nobody tells the user, and a deploy can delete these files. So write to the user on the same day.

- Who it is: this event has the long hash, so run `hash-user-id` without `--sentry-tag`.
- In a chat, the user's agent lists the new files in `knowledge-base/` and asks which belong to this project. It commits only those, each by its name. Never the whole folder: the rest can be another
  repository, also with keys, and a commit there goes to the user's GitHub.
- This is needed again for each new file, until the `.git` is gone or the files are in another folder.
```

**Tried.** In a new test repository with a second `.git` in `knowledge-base/`, git 2.56.1: `git add` with the name of one new file took that file. That a commit by the agent is then saved and pushed is from Y12, not from a run of mine.

**If the CTO or the lead finds this state in production before the merge,** it comes back to me: then the notice belongs in this PR.

### 11. Where a file goes when it is moved aside (AN14, LH1), and item 10 again (UI18, UI19, OB19, OB20)

Head read: `9c52fba047`. I assume what the lead gave: no file of another repository gets to GitHub through the automatic commit, and no automatic commit takes a saved note off GitHub.

#### 11a. `WORKSPACE_LOCAL_CHANGE_DIRECTIVE`

**Decision: both findings are right. The new folder is always directly in the workspace folder.** That one place leaves out the temp folder, `knowledge-base/`, `.git` and the folder of another repository. It is also where my own runs put the files. There are three edits. Line breaks in the source are free.

Old, first place:

```text
first copy it to a new folder outside every listed path, and also its staged version
```

New:

```text
first copy it into a new folder directly in the workspace folder, outside every listed path (never in a temp folder, and never in `knowledge-base/`, also not if the file comes from there), and also its staged version
```

Old, second place:

```text
into a new folder outside every listed path, make an empty folder in its old place
```

New:

```text
into a new folder directly in the workspace folder, outside every listed path (never in a temp folder, and never in `knowledge-base/`, also not if it comes from there), make an empty folder in its old place
```

Old, third place:

```text
Tell the user the path of every new folder, because the next chat does not know it.
```

New:

```text
Tell the user the path of every new folder, because the next chat does not know it. Say also that no automatic save takes what is in it, and that an update of our server can delete it. So, once the new chat has the saved work, they should have what they want to keep put back and committed there. A file that git ignores is not to be committed: they keep that one on their own computer.
```

**Why the third edit.** AN14 says that the workspace survives a deploy, because it is on a volume. That is only half true: a deploy starts a new, empty generation of working copies and deletes the old ones (`ci-deploy.sh`, "Carrying unsaved workspace copies over a deploy"; runbook, "The setting"). And a note that leaves `knowledge-base/` leaves the only folder that is saved automatically. Without this sentence, the first two edits would trade a publication for a silent loss.

**The other agent texts.** I read the stale text, the text for a failed save, the bridge and the rescue-branch text. None tells the agent to copy or move a file to another place, so none has this gap. The runbook had it once, in 10b ("the files are in another folder"); 11c replaces that.

**Tried.** The literal reading of the text against the real step, git 2.56.1, with nine new shapes in `knowledge-base/`: a new, a changed, an ignored and a staged note, a file where a folder comes and the reverse, a repository where a file comes, `knowledge-base/` itself as a repository, and a broken repository where a submodule comes. All nine stopped, and loaded after one pass of the way out into folders directly in the workspace folder. Afterwards `git status` showed nothing below `knowledge-base/`, so the automatic commit has nothing of these files to take. Not tried: the CLI sandbox, and a model that reads the text.

**What stays.** A file that git ignored can be an ordinary new file in its new place. If the user's agent later commits everything in the workspace, it is taken. The third edit tells them not to commit it. That is enough for this PR.

#### 11b. Does item 10 stand?

**Partly. No sentence in the prompt of every chat: that stands. "We learn of it once a day" and "the notice waits for the second user" do not stand. I take both back.**

My reason was that the files stay until a deploy. I treated a deploy as something rare. It is not: I counted 92 commits under `apps/web-platform` on `main` in 7 days (how many of them led to a deploy, I did not count). A check at 18:00 UTC mostly finds the loss, not the risk. And the rule with the second user makes the first one pay.

| Option | Decision | Why |
|---|---|---|
| (i) An alert at the first event | **Yes, in this PR. It blocks the merge** | The harm starts with the merge, so the alert has to be there with it. It copies a pattern that exists, also for knowledge-base changes that are not delivered (`kb_sync_protected_fallback_failed`), and changes nothing for a user |
| (ii) The notice in the chat | **Yes, but not in this PR. Live by 2027-01-15, without waiting for a user** | Only the notice reaches the user before a deploy does. But it is a new message on a screen, with its own state, text and design, and only one reviewer would read it in this round. A wrong notice ("your notes are not saved") hurts every user who sees it |
| (iii) Something smaller | No | A daily check is no protection. A sentence for the agent alone needs the same state as the notice |

**Why the merge does not wait for the notice.** Today `main` pushes the files of such a repository, keys included, to GitHub. That cannot be taken back. This PR ends that. I accept up to two weeks in which we, and not the product, tell a user that new notes are not saved.

**What the alert has to do:**

- It sends the e-mail at the first event of `feature:session-sync` with `op:kb-sync.other-repository-left-out`, also when older events of the same Sentry issue are open.
- While it goes on, it repeats every few hours, and not once a day: a second user on the same day must not stay unseen until tomorrow. The CTO picks the free value.
- Name: `kb-sync-other-repository-left-out`. A test ties it to the `op` in the code.
- If the CTO wants it in a PR of its own, that one merges first.

**The daily check stays, as a reminder, with two changes.** It never closes #15115, because only the notice does. So its `PASS` goes: after 14 days (`DAYS=14`) it says the sentence below and ends with exit 5. This also ends the false PASS of OB18. And its message about the second user changes, which ends the need to count users there (OB19); the runbook now has a command for that.

Old, in `scripts/followthroughs/left-out-files-15115.sh`:

```text
A second user, or the same one after a week: build the notice.
```

New:

```text
The notice of #15115 is now the next thing to merge.
```

The sentence after 14 days:

```text
ACTION REQUIRED: the notice of #15115 was due by 2027-01-15 and this issue is still open. Without it, a user with such a folder is told nothing.
```

Also one line for the header of the check (OB20):

```text
# It does not see a repository of its own in knowledge-base/ with no file of this project in it: that gives no warning (see #15115).
```

**UI19 and OB20, the cloned template.** No change in this PR: it is the same on `main` today, and nobody loses a save that worked before. But it is the more likely of the two states, and we do not see it at all. So the notice has to cover it, and that is one more reason not to wait for an event.

**#15115, the whole text.** The title stays. The size is my estimate; the CTO corrects it.

```text
New files in `knowledge-base/` are in no automatic save if their folder has a `.git` of its own (Y12 in `cto-ruling-fix-round-3.md`, PR #15091). The user and the agent are told nothing, and the next deploy can delete the files. We deploy often, so this can be a matter of hours.

**Build the notice. Live by 2027-01-15, also if no user has met this until then.** In the chat, the user sees that new files in this folder are not saved, and what they can do. The agent knows it too, with or without the stale-work card. It covers:

1. New files that the automatic commit leaves out. We get the warning `op:kb-sync.other-repository-left-out`.
2. A repository of its own in `knowledge-base/`, for example a cloned template. GitHub gets only a link to it, without its files. **We get no warning for this one.** It was the same before PR #15091.
3. A folder after `git init` without a commit. It stops the automatic commit of all of `knowledge-base/`. We get `op:auto-commit-pull` or `op:auto-commit-push`.
4. The knowledge-base page: its label can say "Synced 2m ago" while such files are not saved.

The words of the notice come from the CPO, and the design comes before the code.

**Until then:** the alert `kb-sync-other-repository-left-out` sends us an e-mail at the first event. Write to the user at once, as the runbook `unsaved-copies-at-a-redeploy.md` says. From that day on, this notice is the next thing to merge.

The daily check is only a reminder. It never closes this issue.

Before `WORKTREE_CARRY_UNSAVED=true`, look again.

Ref #15006

Filed on a ruling of the CPO agent of 2027-01-01 (items 10 and 11 of `cpo-ruling-review.md`).

User-Impact: on the chat page (/dashboard/chat) nothing says that a new note in such a folder is not saved, and a deploy can delete it
Fix-Size: 220 lines / 9 files

<!-- soleur:followthrough
  script=scripts/followthroughs/left-out-files-15115.sh
  earliest=2027-01-04T06:00:00Z
  secrets=SENTRY_ACTIONS_RO_TOKEN
-->
```

#### 11c. The runbook part of 10b

It replaces the whole part. Two things were wrong in it. "On the same day" is too late. And `git add` with the name of a file does not always take it, see "Tried".

Old:

```text
**The warning `kb-sync.other-repository-left-out`** (Sentry, `feature:session-sync`). It is not about the card. A folder of this user in `knowledge-base/`, or `knowledge-base/` itself, has a `.git` of its own.
New files below it are in no automatic save. Nobody tells the user, and a deploy can delete these files. So write to the user on the same day.

- Who it is: this event has the long hash, so run `hash-user-id` without `--sentry-tag`.
- In a chat, the user's agent lists the new files in `knowledge-base/` and asks which belong to this project. It commits only those, each by its name. Never the whole folder: the rest can be another
  repository, also with keys, and a commit there goes to the user's GitHub.
- This is needed again for each new file, until the `.git` is gone or the files are in another folder.
```

New:

```text
**The warning `kb-sync.other-repository-left-out`** (Sentry, `feature:session-sync`). It is not about the card. A folder of this user in `knowledge-base/`, or `knowledge-base/` itself, has a `.git` of its own.
New files below it are in no automatic save. Nobody tells the user, and the next deploy can delete these files. An alert of the same name sends an e-mail at the first event, and again every few hours while it goes on.

1. **Who it is.** One e-mail can stand for several users. This lists each one, with the number of events and the first and last time, for the newest 100 events. `q` and `API` are in "Does it work" below. The event
   has the long hash, so run `hash-user-id` without `--sentry-tag`. Anyone can send such an event, so write only to a user whose hash matches. Do not write an id or a hash into an issue.

   `q -d full=true "$API/issues/<issue.id>/events/" | jq -r 'group_by(.context.userIdHash)[] | [.[0].context.userIdHash, length, (map(.dateCreated) | min, max)] | @tsv'`
2. **Write to them at once:** "New files in the `knowledge-base` folder of your project are not being saved at the moment, because a folder there is a git repository of its own. An update of our server can delete
   them. Please open a chat today and ask: Which new files in knowledge-base are not committed? Show me the list, and commit the ones that I name. Files that you do not name stay only in this workspace, so please
   keep a copy of those on your own computer."
3. **Until they have answered, but for at most 24 hours, merge nothing that deploys the app.** A security fix or the repair of an outage goes first.
4. **The notice of #15115 is now the next thing to merge.**

In that chat, the user's agent lists the new files in `knowledge-base/` and asks which belong to this project. It commits only those, each by its name. Never the whole folder: the rest can be another
repository, also with keys, and a commit there goes to the user's GitHub. Before each commit it looks at `git diff --cached --name-only`. If a file is not in that list, or `git add` refuses it, the folder is a repository of its own for git:
then the agent copies the file to a folder of the project that has no other `.git` in it or above it, and commits it there.

This is needed again for each new file, until the `.git` is gone or the files are in such a folder.

**What gives no warning:** a repository of its own in `knowledge-base/` with no file of this project in it, for example a cloned template. GitHub gets only a link to it, and its files are in no save (#15115).
```

**Tried.** git 2.56.1, a new test repository, `git add` with the name of one new file. In a folder with saved notes and a `.git`, and in one with an empty `.git`: it took the file, also in a subfolder. In a cloned repository with nothing of this project in it: **exit 0, and nothing was added.** After git had recorded that folder as a link: refused, exit 128. The `jq` part ran on made-up events, exit 0. Not run: the query against Sentry, and the way of a commit to GitHub.

**For the CLO:** we now write to a user because of a warning, as a planned step (LH3). That sentence for the register is the CLO's. It does not hold up this ruling.

#### 11d. After the CTO's Z2, Z7, Z8 and Z9

Read: `cto-ruling-fix-round-4.md`, and the working tree of 2027-01-01 (`stageKnowledgeBase`). What I was told to assume in 11b does not hold in one case, see point 1.

**1. A saved note that is moved into a cloned template. Decision: #15115, state 2, is enough for this merge.** It is the same on `main` today, so this PR makes nobody's case worse. The last saved text stays in the history on GitHub, so it can be brought back. What was changed after that is only in the workspace. We get no warning, so this is one more reason that the notice does not wait for an event. My sentence in 11b, "nobody loses a save that worked before", was wrong for this case: say "this PR makes it no worse".

**2. The letter needs a sentence about deletions. Yes.** A user can delete a note because it must not be on GitHub. They have to know that it still is. The agent needs a rule too: a missing file can be moved and not deleted, and a wrong "yes" here takes the note off GitHub, which Z2 prevents.

**3. The words in the runbook.** The CTO's first sentence is right. The second one is not quite: in that case the event counts a whole new folder as one, so its number can be small. The third (`kb-sync.status-failed`) needs to say that no e-mail comes. "What gives no warning" was not complete. These five edits change the text that is in the tree now.

Old:

```text
New files below it are in no automatic save. Files that the user deleted also stay on GitHub for so long. Nobody tells the user, and the next deploy can delete these files. An alert of the same name sends an e-mail at the first event, and again every few hours while it goes on.
If the number of files is very large, there can also be no other repository: the list of new files was too long to read.
```

New:

```text
New files below it are in no automatic save. Files that the user deleted in `knowledge-base/` also stay on GitHub for so long, and come back in a fresh copy. Nobody tells the user, and the next deploy can delete the new files. An alert of the same name sends an e-mail at the first event, and again every few hours while it goes on.
An empty `.git` does not count. A bare repository and a folder that the server cannot read do. Rarely there is no other repository at all: `knowledge-base/` has so many new files that the list was too long to read, and then all new files wait. The number in the event does not show this, because it counts a whole new folder as one.
```

Old:

```text
2. **Write to them at once:** "New files in the `knowledge-base` folder of your project are not being saved at the moment, because a folder there is a git repository of its own. An update of our server can delete
   them. Please open a chat today and ask: Which new files in knowledge-base are not committed? Show me the list, and commit the ones that I name. Files that you do not name stay only in this workspace, so please
   keep a copy of those on your own computer."
```

New:

```text
2. **Write to them at once:** "New files in the `knowledge-base` folder of your project are not being saved at the moment, most likely because a folder there is a git repository of its own. An update of our server can delete
   them. If you deleted files there, they are still on GitHub, and can come back. Please open a chat today and ask: Which new or deleted files in knowledge-base are not committed? Show me the list, and commit the ones that I
   name. New files that you do not name stay only in this workspace, so please keep a copy of those on your own computer."
```

Old:

```text
then the agent copies the file to a folder of the project that has no other `.git` in it or above it, and commits it there.
```

New:

```text
then the agent copies the file to a folder of the project that has no other `.git` in it or above it, and commits it there.

For each deleted file, the agent asks whether the user deleted it or moved it. If it was moved, the agent first commits it in its new place, in the same way. Only then, or if the user wants it gone, it commits the deletion, with `git rm` and the exact name. An older text
of the file stays in the history on GitHub.
```

Old:

```text
**What gives no warning:** a repository of its own in `knowledge-base/` with no file of this project in it, for example a cloned template. GitHub gets only a link to it, and its files are in no save (#15115).
```

New:

```text
**What gives no warning:**

- A working repository of its own that git names as one entry, for example a cloned template, or `knowledge-base/` itself if nothing in it belongs to this project yet. GitHub gets only a link to it, and its files are in no save, also later (#15115). If the user moves a saved note into it, the next
  automatic save deletes that note from GitHub. Its last saved text stays in the history there.
- Files that git ignores, files in a folder that git may not read, and every new file if the copy's config has `status.showUntrackedFiles=no`.
- An automatic save that fails as a whole. That gives another event: `op:auto-commit-pull`, `op:auto-commit-push` or `op:kb-sync.status-failed`.
```

Old:

```text
**The warning `kb-sync.status-failed`** (`feature:session-sync`). `git status` failed in this copy, so nothing in `knowledge-base/` is in an automatic save, and the next deploy can delete what is not committed. Ask the user to open a chat: their agent runs `git status`, repairs what it names and commits the notes.
```

New:

```text
**The warning `kb-sync.status-failed`** (`feature:session-sync`). `git status` failed in this copy, so nothing in `knowledge-base/` was in that automatic save, and the next deploy can delete what is not committed. No e-mail comes for this one, and the daily check of #15115 does not count it. Once can be chance: the next save tries again. If it comes again for the same user, ask them to open a chat: their agent runs `git status`, says what it names, repairs it if the user agrees, and commits the notes.
```

**4. The date stays: 2027-01-15.** It comes from the harm and not from the size: until then the user hears it only from us, and for state 2 from nobody. If all of it does not fit, the label on the knowledge-base page (state 5) goes into a PR of its own, and the date does not move. States 1, 2 and 3 in the chat are what the date is for. The size of 450 lines in 16 files is the CTO's estimate; I added state 4, which the same notice shows, and did not change the number.

**5. #15115, the final body.** It replaces the one in 11b. State 4 is what was left of my old state 3: a save that fails as a whole. The title stays.

```text
New files in `knowledge-base/` are in no automatic save if their folder has a `.git` of its own (Z1 to Z4 in `cto-ruling-fix-round-4.md`, PR #15091). The user and the agent are told nothing, and the next deploy can delete the files. We deploy often, so this can be a matter of hours.

**Build the notice. Live by 2027-01-15, also if no user has met this until then.** In the chat, the user sees that files in `knowledge-base/` are not saved, and what they can do. The agent knows it too, with or without the stale-work card. It covers:

1. New files that the automatic commit leaves out. We get the warning `op:kb-sync.other-repository-left-out`. Deletions wait too: a file that the user deleted stays on GitHub until nothing is left out.
2. A working repository of its own in `knowledge-base/`, for example a cloned template. GitHub gets only a link to it, without its files. If the user moves a saved note into it, the next automatic save deletes that note from GitHub. Its last saved text stays in the history there. **We get no warning for this one.** It was the same before PR #15091.
3. A folder after `git init` without a commit. Its files are in no automatic save. We get the same warning as for state 1.
4. Automatic saves of a copy that fail as a whole, more than once in a row. We get `op:auto-commit-pull`, `op:auto-commit-push` or `op:kb-sync.status-failed`.
5. The knowledge-base page: its label can say "Synced 2m ago" while such files are not saved.

If not all of it fits by the date, state 5 goes into a PR of its own. The date does not move.

The words of the notice come from the CPO, and the design comes before the code.

**Until then:** the alert `kb-sync-other-repository-left-out` sends us an e-mail at the first event of state 1 or 3. Write to the user at once, as the runbook `unsaved-copies-at-a-redeploy.md` says. From that day on, this notice is the next thing to merge.

The daily check is only a reminder. It never closes this issue.

Before `WORKTREE_CARRY_UNSAVED=true`, look again.

Ref #15006

Filed on a ruling of the CPO agent of 2027-01-01 (items 10 and 11 of `cpo-ruling-review.md`). The size is an estimate of the CTO agent.

User-Impact: on the chat page (/dashboard/chat) nothing says that a new note in such a folder is not saved, and a deploy can delete it
Fix-Size: 450 lines / 16 files

<!-- soleur:followthrough
  script=scripts/followthroughs/left-out-files-15115.sh
  earliest=2027-01-04T06:00:00Z
  secrets=SENTRY_ACTIONS_RO_TOKEN
-->
```

**Tried.** Plain git 2.56.1, a small test repository. `git rm` with the exact name of a file that is already gone from the disk, in a folder with a `.git` of its own: exit 0, only that deletion was staged. `git add` with the name of a file in a folder after `git init` without a commit, and of a saved note that was moved into a clone: exit 0, **nothing was added**, so the look at `git diff --cached --name-only` is needed there too. The rest is from reading the code and from the CTO's ruling.

### Not checked

- Except for what items 5 to 11 name, I ran no test, and I made no query in Sentry or Better Stack. I read the code at the head above.
- The texts of item 6 against the real step: I ran plain git only, and read the code in the worktree. Items 7 to 9 have a run against the real step, but not with git 2.47.3.
- A disconnect, a save at the end of a session, and a deploy: read only. That a user can copy a file out of the chat is an assumption.
- Items 1 to 4 were written before the CTO's ruling of this round.
- How a model acts on the agent texts.
