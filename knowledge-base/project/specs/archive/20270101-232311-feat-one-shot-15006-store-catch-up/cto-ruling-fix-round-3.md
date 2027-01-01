---
title: CTO ruling on fix round 3 of PR #15091 (Y1 to Y9)
date: 2027-01-01
type: ruling
issue: 15006
---

# CTO ruling, fix round 3 at cc26080041 (binding)
By the CTO agent. Where they differ, Y1 to Y9 win over X1 to X10 and everything before. `SCU` is `server/store-catch-up.ts`.
In `/tmp/claude-1000/s/915028533335/scratchpad/cto-fix4/`: `scu.patch` (all code), `cases.ts` (the tests, with their places), `new.test.ts` (your uncommitted test file with the cases put in, by `mktest.py`), `map.mjs`, `bench.mjs`.

## Y1. The look at the files has no count. It pauses, and the 20 s end it (SEC9, PERF-10, PERF-11, CQ12). Replaces X4
Ruled by CTO agent, 2027-01-01: every loop over paths in `deletionInTheWay` calls `pause()`, which after 10 ms lets the process do its other work and throws when the 20 s of the checks are over; `WALK_SPARE` and the budget go - the harm was a blocked process, not the number of files. A count is a guess that has to be right for every shape of folder: it missed SEC9 and refused an honest tree for good. The deadline was already there, and now it works.

Measured with `bench.mjs` (git 2.56.1; SEC9 also in the production image):

| Input | Old: total, longest stall | New: total, longest stall |
|---|---|---|
| SEC9: 100 paths, 1,950 folders deep | 9.6 s, 6.6 s | 9.7 s, 14 ms (image: 13.2 s, 18 ms) |
| The same, with 100 staged files beside them | 9.6 s, 6.6 s | 10.0 s, 16 ms (image: 12.8 s, 22 ms) |
| PERF-10: clean tree of 11,000 folders becomes a file | refused for good | passes, 0.7 s, 14 ms |
| 100,000 empty folders in the way | refused for good | passes, 6.3 s, 4 ms |
| 110,000 new files | 0.7 s, 0.5 s | 1.1 s, 46 ms |
| 110,000 deleted files | 0.9 s, 0.6 s | 1.1 s, 49 ms |

- **Rejected: one count for all disk calls.** SEC9 makes 195,001, and an honest save of 110,000 files makes as many. No number separates them.
- **PERF-11 is rejected.** That `lstat` is read: it throws. I took it out and ran it. With a folder that cannot be read, git then failed in the merge, and this process refused the copy from then on (`broken_merge_before`). With it, the step stops at `local_changes` with `EACCES`, and the next start works. There was no test for this; `cases.ts` has one.
- **Dissent:** who makes such a tree holds the two locks of that one copy for up to 20 s at each start. It is their own copy.

## Y2. No setting can choose another merge strategy (SE17). Amends S7
Ruled by CTO agent, 2027-01-01: pin `pull.twohead=ort`, and refuse a branch with `=` in its name (`filter_config`) if its `mergeoptions` are set - git takes a strategy from three places only: the command line, `mergeoptions` and `pull.twohead`. The first is ours, the other two are now closed.
- **No check after the merge instead.** At the next start a copy that is ahead through `-s ours` looks like one in which the user made that merge himself. The commit does not tell them apart.
- **Another way to be at or ahead of the saved commit without its content:** I know of none except the user's own commits. That is from git's documented settings and the map, not from a proof.
- `configRunsAProgram` is now `configIsUnsafe`. The test of W2 names the pattern of the last check; `cases.ts` (4) has the new one.
- **T16 changes:** with merge options that branch gives `copy_behind/filter_config`; without them, `forwarded`.

## Y3. A repository of the user's can stay where the saved work has a new submodule; for the rest, move the whole folder (AN12, AN13). Amends X3 and X9
**What the real CLI does.** I ran the binary of `claude-agent-sdk-linux-x64` with its sandbox on, in a network namespace without a network, against a small local server that plays the model. No key and no credential: the variable held the text `placeholder-not-a-key`. The settings were like ours, not built by `buildAgentSandboxConfig`.

| Repository | Move the contents | Move the whole folder | `cp -a` |
|---|---|---|---|
| Directly in the workspace folder (`tool/`) | fails for `.git`, `.mcp.json`, `.vscode`, `.bashrc`, `.gitmodules`: "Device or resource busy"; the rest moves, so the repository is torn in two | fails, nothing moves | works |
| Deeper (`x/tool`, `a/b/c/d/deep`) | not needed | works, with all those files in it | not needed |

So no instruction works in every form. In `tool/` the agent can neither move nor delete the `.git`, and the card would stay for good. The likely case is a repository that the user cloned on both hosts, and that one of them saved as a submodule.

Ruled by CTO agent, 2027-01-01: (1) a folder that is itself a working git repository is not in the way of a new submodule at exactly that path; (2) in every other case the agent moves the whole folder, never its contents - git leaves such a repository alone, and `git status` goes on showing it ("M tool"). What X9 found was the broken `.git`. git itself now answers that question: `ls-files` with the folder as the copy. It runs nothing that the repository's config names (ran: `core.fsmonitor`, filters, hooks and six more keys).
- Still in the way: a `.git` that git cannot read (broken config or index, an empty folder, a file or a link), and any repository where the saved work has a file or a link.
- **Rejected:** a list of the parts a repository needs (`HEAD`, `objects`, `refs`). My map found four broken forms that pass it.
- **Dissent:** a repository that breaks after the load makes `git status` fail in the whole copy. That is true of every recorded repository today (OB17).

**New clauses for the agent; the CPO words them** (`WORKSPACE_LOCAL_CHANGE_DIRECTIVE` and its copy in `workspace-storage-notice-dispatch.test.ts`):
1. In the list of what is in the way, at `160000`: not if the folder itself is a git repository in which `git status` works.
2. Move the whole folder to a new folder outside every listed path, then make an empty folder in its place. Do not move its contents piece by piece.
3. If the move fails ("Device or resource busy"): the agent cannot move a repository that lies directly in the workspace folder. Leave it whole, delete nothing in it, and tell the user to write to us.
4. Tell the user the path of the new folder, because the next chat does not know it.
5. Delete the sentence that begins "If that folder is exactly a path with the new mode `160000`". It is no longer needed.

**Runbook, row `local_change`.** OLD: "The agent can move the content of such a folder aside." NEW: "The agent can move such a folder aside, unless it lies directly in the workspace folder: its sandbox does not allow that. Then the user writes to us: \"To get a fresh copy\"."

## Y4. The token's `scope` after the merge of `main` (H1)
Ruled by CTO agent, 2027-01-01: no code - our only caller passes `GIT_READ_TOKEN_PERMISSIONS` (`contents: read`), and GitHub enforces that. The old guard on the verbs stopped our own code, not a stolen token.
**ADR, "What a changed config can still reach".** OLD: "and a token that can only read this one repository." NEW: "and a token that can only read this one repository. GitHub enforces that through the token's permission (`contents: read`). The function that hands it out (`scope` in `git-auth.ts`) does not: with another permission it would also push."

## Y5. Two conditions without effect (S1)
Ruled by CTO agent, 2027-01-01: delete both in this change - the map gives the same answers without them on both gits, and a condition without effect makes the next reader look for a reason.

## Y6. Files of a repository that become ordinary files (P3-1)
**Replaced by Y12.** Ruled by CTO agent, 2027-01-01: an ADR line, no code - nothing is lost or hidden. It is the second line of Y7, 6.

## Y7. ADR-358 and the runbook, exact changes
1. **AR1.** OLD: "a sparse copy before every other local change, and that before a filter." NEW: "a sparse copy before every other local change, and that before a filter. Only what git's own merge finds (an edited file, or an unsaved file where the saved work has one) comes after the filter."
2. **AR2, CQ10, S2.** OLD: "(`cto-ruling-review.md` and `cpo-ruling-review.md`, which win over `cto-ruling.md` and `cpo-ruling.md`)". NEW: "(`cto-ruling.md`, `cto-ruling-review.md`, `cto-ruling-fix-round-1.md`, `-2.md` and `-3.md`, and `cpo-ruling.md` and `cpo-ruling-review.md`; where two of one author differ, the later one wins)". The header of SCU is in the patch.
3. **CQ11, SEC10.** In the patch: the comments on `StepFailed` and on the lock file's name.
4. **Row `local_change`, P3-2.** OLD: "a deleted file that would come back;" NEW: "a deleted file that would come back under its name;". In the same row OLD: "anything unsaved, or a git repository, in a folder whose place the saved work gives to a file, a link or a new submodule". NEW: "anything unsaved, or a git repository, in a folder whose place the saved work gives to a file, a link or a new submodule, except a working repository exactly where the new submodule comes". **Row `filter_config`.** OLD: "names a filter or a hook, makes the copy sparse," NEW: "names a filter or a hook, has merge options for a branch with `=` in its name, makes the copy sparse,".
5. **"Why these checks".** OLD: "and with a broken `.git` in it `git status` fails in the whole copy, so both stop the step too." NEW: "and with a broken `.git` in it `git status` fails in the whole copy, so both stop the step too. A working repository there does not: git still shows it, and the agent's sandbox cannot move a repository that lies directly in the workspace folder. The look has no limit on the number of files. It pauses for the other work of the process, and ends with the 20 s of the checks."
6. **Accepted.** Delete "A folder with more than 10,000 entries beside those that the saved work deletes counts as in the way." OLD: "If the saved work replaces a recorded repository by files below its name, they are written inside the repository that is here. Nothing in it changes." NEW: "If the saved work has files below a folder that is a git repository of the user's here, recorded or not, they are written inside it. Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, and the saves can take them." Add:
   - "A file that the user deleted here without saving that comes back under its new name if the saved work renamed it." (SE18)
   - "If the saved work has a `.gitmodules` that git cannot read, and the copy has a recorded repository, `git status` fails in the whole copy, as in a fresh clone. Correcting the file repairs it." (SE19)
   - "In a folder without write permission a deletion of the saved work is not done. The file stays as an unsaved one, and the outcome is still `forwarded`." (SE20)
   - "If a linked worktree was forced onto the same branch, it shows the new saved work as staged for removal, and a commit there takes that work back." (SE21)
   - LG3: "If the saved work brings a `.gitattributes` that changes line endings, such as `* text=auto`, `git status` still lists a file in which only the line endings were edited, but `git add` stages nothing, so the saves leave that edit out."
7. **Runbook.** Row `git_lock_file` (SE22): OLD "No file is half-written." NEW "No file is half-written, unless the process was stopped during a merge." Row `merge`, `broken_merge_before` (OB16), add to the last column: "With `exitStatus=128`, first let the user's agent run `git status`. If that fails on a submodule, nothing was written: the `.git` of that folder has to be repaired or taken out." Row `filter_config`: after "(often Git LFS) or a hook," add "has merge options for a branch with `=` in its name,".

## Y8. Tests and OB17
Ruled by CTO agent, 2027-01-01: write T14, T15, T17 and T18 as proposed, T16 as in Y2, and file OB17 as an issue - it is the same on `main`, one WARN line in a shared function, and this change adds no new way into it.

## Y9. A plain file in the place of a folder above a recorded repository that the saved work deletes
Ran: git itself refuses, and the result is `copy_behind/local_change`; the file stays. No code. `cases.ts` has the test, and the map has four states of this kind for every pair of versions.

## Checked
On the final patch, git 2.56.1 and the production image (2.47.3):
- Map: 5,012 cells on each, none with harm. Random pairs: 1,585 and 1,581, none. git alone did harm in 770 of those cells.
- Real-git suite with `cases.ts`: 205 of 205 on each. Seven tests are red on the old code. The one for an unreadable folder is green there, and red without the `lstat`.
- `tsc`: clean. `git apply --check` against the worktree: clean.

Not verified: the sandbox with our own settings or in the production container; how often a repository is cloned on both hosts; SE18 to SE22, LG3 and P3-1 are the seats' runs, not mine; the other suites (`workspace-storage-notice*` stays green only until the CPO's words change it); the walk on a slow disk.

## Y10. A failed `git status` is reported in this PR (OB17). Replaces the last part of Y8
Ruled by CTO agent, 2027-01-01: in this PR, one warning in `readStatus` - measured 38 changed lines in 3 files, so the filing gate is right and my "issue" was wrong. The user's `knowledge-base/` edits stay uncommitted in that state, and today nobody learns of it.
- **Code and test:** `/tmp/claude-1000/s/915028533335/scratchpad/cto-y10/ob17.patch`. It applies to the worktree as it is now. The warning is `feature=session-sync`, `op=kb-sync.status-failed`, with the gate, the hashed user and git's exit status, errno or signal; no path and no text of git. At most one per copy in 5 minutes. It goes to Sentry and, at WARN, to the log. No alert rule names this `op`, so it pages nobody.
- **Who becomes louder:** `syncPull` and `syncPush`, which are all production callers. `getAllowlistedChanges` has only tests. A refused `.git` is still reported as `git-refused`, once. New is every other failure: exit 128, the time limit, and a list that is too long for the buffer.
- **`readTrackedStatus` stays as it is.** Its null already stops the merge as `merge_refused` or `merge_unverified`, and the pull reports both. Read, not run.
- **Checked:** the new test is red on the old code. With the patch, the 15 suites of the sync and its git runner pass (493 tests, 6 skipped, 1 todo), and `tsc` is clean. git 2.56.1 only.
- **Dissent:** how often this state exists in production is not known. If it is common, this `op` shows it, and then it gets an alert.

## Y11. Moving a repository aside on our side
Ruled by CTO agent, 2027-01-01: not in this PR; file the issue before the merge - it lets the server move a user's folder, outside the sandbox and at the word of an agent, and it needs its own security read. After Y3 few users can need it, nothing is lost without it, and the CPO's address is the way out until then.

**Measured, throwaway version:** 105 changed lines in 6 files. Code and tests alone are 101 lines in 4 files, so without the ADR, runbook and agent text it would sit at the gate's limit, not far above it. It is not complete either: an event for a move that worked, the register line and a test for a swapped target are missing. Diff: `move-aside-throwaway.diff` in the same folder. 216 tests of the real-git suite pass with it, 11 of them new, and so do the 57 of the agent text.

**Design.**
1. **Who starts it:** the user, in their own chat. The agent writes the folder's name to `.soleur-move-aside` in the workspace folder, and the next start that finds the copy behind does the move and removes the request. So it needs no new route, tool or screen.
2. **What it refuses:** anything but one plain name directly in the workspace folder that is a real folder with a real `.git` folder in it. So no path, no name that begins with a dot, no link.
3. **Where the folder goes:** whole, by a rename, to `moved-aside-<letters>/<name>` in the same workspace, with an empty folder in its old place. There the agent can handle it, because it is one level deeper.
4. **Which lock:** the permission lock and then the git lock, both of which this step already holds, after the wait for git's lock files and before the look at the files.
5. **The risk:** the agent can swap the target for a link into another workspace between the two calls. So the target is opened without following links, and the rename goes through that open handle.

I ran the move from outside while a `bwrap` sandbox held `tool/` and its `.git` as mounts. It works, and the files that were read-only inside stay so.

**The issue** (the lead files it; the CPO's flip is its trigger). Attach the diff as a comment, because the scratch folder does not last:

```text
When the newer saved work has a file where the user has a git repository directly in the workspace folder, the copy is not updated and the stale-work card stays. The agent's sandbox cannot move that folder, so the user has to write to hello@soleur.ai. Nothing is lost.

Wanted: when the user asks for it, the server moves the folder aside. The design and the risks are in `cto-ruling-fix-round-3.md` Y11, in the spec folder of PR #15091. A throwaway version is in a comment here.

The size includes the ADR, runbook and agent text. Without them it is 101 lines in 4 files. An event for a move that worked, the register line and a test for a swapped target come on top.

Build it when a second user writes about this.

Ref #15006

User-Impact: on the chat page (/dashboard/chat) the stale-work card stays until we answer, and the user works without their newest saved files
Fix-Size: 105 lines / 6 files
```

## Y12. The automatic commit leaves out the new files of another repository. Replaces Y6
Ruled by CTO agent, 2027-01-01: the CLO's form 1 - the cause is the automatic commit, not the catch-up. The same way in through the pull from GitHub is open on `main` today, and one filter in the commit closes both. Y6 looked at loss only and missed the disclosure.

- **Rejected, form 2:** it leaves the pull from GitHub open, needs a second change for it later, and stops a start that loses nothing. **Rejected, as it is:** a push cannot be taken back.
- **Code and tests:** `/tmp/claude-1000/s/915028533335/scratchpad/cto-y12/y12.patch`, against the worktree as it is now: 2 files of code (94 lines added), 3 of tests. `pathsToCommit` in `connected-repo-git.ts` runs directly before `git add`, in the pull and in the push.

**The rule.**
- **What is left out:** every new file below a folder that has an entry named `.git`, at any depth from `knowledge-base/` down: a folder, a file, a link, also a broken one (as X9). A folder that cannot be looked at counts as one. Only the copy's own `.git` does not count.
- **What is still committed:** a change or a deletion of a file that this repository already has there. It is the project's own file, and the user's edit of it would otherwise stay behind without a word. So the other files of a recorded repository are left out after the change, and the file from the saved work is not. What the user or the agent staged or committed there themselves also goes, as before: that is their own act.
- **A working repository without such a file** stays one entry and is recorded as a submodule, by its commit id only, as before.
- **Names are names.** The paths go to git as `:(literal)`. Before, a file named `*` would have taken every other file with it.
- **What the user sees:** nothing new. The push and the held-files check compare commits, so they do not see these files; `git status` lists them, and they stay where they are. Before the change that made them visible they were not saved either.
- **Signal, as in Y10:** one warning, `feature=session-sync`, `op=kb-sync.other-repository-left-out`, with the stage, the hashed user and the number of files; no path. At most one per copy in 5 minutes, and it pages nobody.
- **The race:** if a `.git` comes into a folder between the look and `git add`, its files can still go. Accepted: this is the time of one git start, and until then they were ordinary files of this copy. A second look after the `add` has the same gap before the commit.
- **Cost:** the looks are asynchronous, one per folder. 20,000 new files in 400 folder trees: 39 to 79 ms, longest stall 3 ms. Nothing new: no look at all. One more git read, only if there is a new folder.

**Who else takes the listing.**

| Place | Result |
|---|---|
| `syncPull`, `syncPush` | Covered; they are the only callers of the commit |
| `getAllowlistedChanges` | Only tests call it. It still gives the full list |
| In-flight checkpoint | Not affected. It takes these files, but into a local ref `refs/checkpoints/*`; the save sends branches and tags only |
| KB sync route, `workspace-sync.ts` | Not affected. It commits nothing, and its status run does not list untracked files |
| KB push (`kb-sync-publish.ts`), held-files check | Not affected. They read commits |
| Snapshot of `WORKTREE_CARRY_UNSAVED` | Off, stays off. It would put these files into the user's own store, not on GitHub, which is its purpose. No issue |
| Semantic index | Not affected. It walks the folder and does not ask git, so nothing changes for it here |
| `_cron-safe-commit.ts` | Not affected. It works in the jobs' own clones |

No issue to file.

**Checked, git 2.56.1 and the production image (2.47.3).** `other-repository-not-published-real-git.test.ts` runs the real catch-up, pull and push and then reads the repository that stands for GitHub: 7 of 7 on both, 5 red on today's code on both, with `secret.env` on the remote. It has the recorded and the unrecorded repository, and a name that only `.git/info/exclude` has. The seventh row is a state that is the same on `main`: from GitHub with an unrecorded folder, the pull records the folder first, so the merge conflicts and the push waits; nothing is published. Six mutants, six red. The sync and git-runner suites pass on both, except "matrix 2b (TD-forge)" on 2.47.3, which fails on `main` too. 2.56.1 only: the catch-up suite (277 tests with two others) and `tsc`. Six assertions in `session-sync-path-allowlist.test.ts` now expect `:(literal)`. `git apply --check` is clean.

**ADR-358, "Accepted".** OLD: "Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, and the saves can take them." NEW: "Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, also those that only its own `.git/info/exclude` names, and a commit by the user or the agent can take them. The automatic commit does not. Of such a folder it takes only what this repository already has there, and one warning (`kb-sync.other-repository-left-out`) says how many new files it left out." The first two sentences are E53.

**Runbook.** OLD: "A git repository inside the copy is in no save: its commits, branches and unsaved files are only there." NEW: "A git repository inside the copy is in no save: its commits, branches and unsaved files are only there, and so is a new file that somebody put into its folder for this project."

**E50 and E53** are true for this form, for the pull as well. For the CLO's short read: the patch and the test.

**For the CPO, not a condition of the merge:** if the saved work has files in such a folder and the agent puts a new project file beside them, that file is in no automatic save and nobody says so. A sentence for the agent can cover it: commit such a file yourself, by name, after asking.

**Dissent:** a user with a leftover `.git` directly in `knowledge-base/` now has new notes that are not saved automatically, with a warning to us only. Before, they were. I do not know how often that exists; if the warning shows it, it gets a card.

**Not verified:** the real GitHub; a slow disk; the race itself.
