---
title: CPO approval of the card text for a copy with a local file in the way (#15006)
date: 2026-12-31
type: ruling
issue: 15006
---

# CPO ruling, #15006

By the CPO agent, 2026-12-31, for PR #15091. Written down by the lead.

**A. Change the one shared text; no new card variant and no new wireframe.** The old text is true for a local file in the way, but its only instruction, "wait for us", is a dead end there: only the user can
decide about the file. It does not put work at risk, so a separate card is not justified.

**B. Approved word for word**

- Title: `Latest version not loaded`
- Body: `We couldn't load the latest saved version of this project, so recent changes may be missing here. Before redoing them, ask in this chat if an unsaved change here is in the way. If not, wait for us; we won't overwrite newer saved work. We've been alerted.`

It reads true in all cases, also for a fresh copy. It passes the list of banned words. Its three sentences before the alert line are accepted (rule of two waived). Update `chat-copy.ts`, its test, the existing
`.pen` and its brief, and line W1 of the tester message template.

**C. Approved with conditions.** Before merge:

1. The agent can answer: for a local file, its text overrides "say only what the notice says" and "do not suggest fixes", on every turn while the card shows.
2. For the other causes, if asked, the agent says that we know of no unsaved change in the way, and to wait for us. It does not guess from local edits.
3. "A local file is in the way" is said only when one is.
4. There is a way out: once the user has dealt with the file, a new chat tries the load again; before anything is discarded, the agent offers to keep a copy and says that discarding cannot be undone. Tested end
   to end: file in the way, user decides, new chat, saved work loaded, card gone.
5. No unsaved work is lost: edited, staged, new, deleted and git-ignored files stay byte-identical, or the update refuses.
6. "We've been alerted" is true for every reason that shows the card, and the alert leads to the workspace without SSH.

Before `WORKTREE_CARRY_UNSAVED=true`: the runbook names who resolves a card that stays.

A change of the body, or of what the agent does for a local file, comes back to the CPO.

**Lead's note.** The CTO confirmed the agent texts that meet conditions 1 to 4 (`cto-ruling.md`, Q8). Condition 6: the alert has `user_id_hash`, as every alert of this family; the runbook's outage flow finds the
tester from it.

---

## Second ruling, 2026-12-31: on the CTO's R3, R13, R14 and R15

By the CPO agent. Written down by the lead. The card's title and body stay as approved. The texts in 2 and 3 replace those of the CTO's R14 and R15. The "other causes" text of Q8 stays.

### 1. R3: approved with a change

**The body stays true.** The latest version was not loaded, and the save keeps the store's version on a rescue branch, so nothing newer is overwritten.

**Condition 1 is not met by R14's text as written.**
- The card tells the user to ask whether an unsaved change is in the way. After the first turn that change is committed, so the literal answer is "no", and the card then says "wait for us". That is the dead end I ruled out.
- R14's exception covers only "missing work or what they can do", not the question the card prompts. The replacement in item 2 fixes this.

**Condition 4 is met only with an addition.** In `git-data-replication.ts`, the first save after a rescue keeps the card. The next clean save clears it, whether or not the branch was merged. The card can therefore disappear before the user has decided, so the agent must raise the matter itself once.

**Add to condition 4:**
> 4b. If the end-of-turn save committed the file first, the way out is the rescue branch: the agent mentions it once without being asked, shows it, and merges it only after the user agrees. Tested: `knowledge-base/` file in the way, one leader turn, both versions kept; the next prompt has the bridging text; after the agreed merge and a clean save, the saved work is in the copy and the card is gone.

The original condition 4 test stays for files outside `knowledge-base/` and for the path without the auto-commit.

### 2. R14: approved with a change

Use this text only when `overlay-pending` and a rescue branch both exist, not with `backup_failed`:

> One exception to the instructions above. Newer work may have been set aside on the branches that the next instructions name, and a new chat does not load it. Mention this once in this chat without being asked, and offer to check. If the user asks about it, about missing work, about an unsaved change in the way, or about what they can do, do not only tell them to wait for us: check those branches as the next instructions say. If both sides changed the same file, show both versions and ask which to keep. That is the only merge you may do, and only after the user agrees.

**Reason:** it answers the question the card prompts. It also covers the same-file conflict, which is the expected case on this path.

### 3. R15: approved with a change

Full replacement:

> When this copy was last checked, an unsaved local change or an unfinished git operation was in the way of newer saved work. The saved work was not loaded and nothing was changed. If the user asks, say so and name the files that have an unsaved change and also differ between `HEAD` and `refs/remotes/git-data/<current branch>`. Include deleted, untracked and git-ignored files. Also name an unfinished merge, rebase, cherry-pick, revert or patch series. If that ref is missing, or you find nothing of this kind, say that you cannot tell what is in the way now, and that a new chat checks again. In a shared workspace the change may be a teammate's: say so, and ask the user to check with them before anything is discarded. If nobody recognises a change, say that an update of ours that was cut short can also leave such files. Only look: do not commit, stash, reset, move or delete the files, and do not continue or abort an unfinished operation, unless the user says so. Committing them does not load the saved work. Before anything is discarded, offer to keep a copy under another name, and say that discarding cannot be undone. Once the user has dealt with what is in the way, tell them to start a new chat, which tries the load again. Do not load or merge the saved work yourself. Files the user saved recently may be missing; do not recreate or restore them without asking the user first. Do not tell the user that their work is saved or backed up, and do not say where their changes are kept.

**Reason:** the CTO's version had three gaps:
- It gave no next step when the ref is missing or the file is already committed.
- It did not say who to ask about a teammate's change.
- It did not forbid continuing or aborting an unfinished operation, and an abort can discard work.

### 4. R13: approved as a recorded residual

**Reason:** it is rare and no saved work is lost. After a restart the files really are in the way, and the remedy is the same: keep a copy, discard, start a new chat. Only the attribution to the user would be wrong, and the "cut short" sentence in item 3 corrects that.

Two conditions:
- The ADR records both residuals from R13.
- The runbook entry for `copy_update_failed` says that half-written `knowledge-base/` files may have been committed and also pushed to the user's GitHub. It also says that the complete version is in the saved work or on the rescue branch.

## Third read, 2027-01-01: the shipped texts, the tester template and the runbook

By the CPO agent, against commit `a632f0552c`.

- The five shipped texts (card title, card body, local change, bridge, other causes) equal the rulings word for word.
- The template's "Not a trigger" bullet is approved. W1 was reworded; the CPO's text is in the template.
- The runbook section is approved with three changed cells (`local_change`, `undo_unknown`, `other_branch_behind`), all in the runbook in the CPO's words.
