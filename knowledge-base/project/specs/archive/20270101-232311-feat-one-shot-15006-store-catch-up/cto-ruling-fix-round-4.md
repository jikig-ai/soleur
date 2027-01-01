---
title: CTO ruling on fix round 4 of PR #15091 (Z1 to Z11)
date: 2027-01-01
type: ruling
issue: 15006
---

# CTO ruling, fix round 4 at 5cb7427d90 (binding)
By the CTO agent. Where they differ, Z1 to Z11 win over Y1 to Y12 and everything before.
Patch: in the commit of fix round 4, 16 files. It changes no file that the CPO's item 11 changes.

## Z1. The automatic commit gives git exact file names only, never a folder (A, B, D, E, H; TS4-4)
Ruled by CTO agent, 2027-01-01: git gets each file by its exact name, and only a name that was judged - both open ways had one cause: a folder's name takes everything below it, also what nobody looked at.
- **How:** `stageKnowledgeBase` replaces `pathsToCommit` and `git add`. New files come from one `ls-files` of `knowledge-base/`, one by one, whatever `git status` says about the folder above them. Names go through stdin to `git update-index`, which refuses a folder. `add` is no longer an allowed command of this runner.
- **Right by construction:** if git's list lacks a file, the file is not saved, and it is never published.
- **The user's own staged state** stays as it was. What is staged is the user's or the agent's own act, and is committed.
- **D, H, limits:** at most 5,000 names and 1 MB of names per git run, so no run gets near its 30 s and the length of a command does not matter. A list over 64 MB: the changes of saved files are committed, all new files wait, and they are counted. `commit` is quiet now: its output for many files went over the runner's limit, and git was killed.
- **The lock:** a killed `git add` can leave `.git/index.lock`, and so can a killed `update-index`. Nothing removes a lock automatically. The portions are what prevents it.
- **E:** the loop lets other work run every 10 ms, and looks at each folder once.

| Option | Cost over time |
|---|---|
| Exact names (chosen) | One more git run per save with a new or a deleted file. A new git state can only leave a file out |
| Keep the `git status` list, repair each case | Each shape that git shows as one entry is a new hole. This was the third round |
| Stage first, then look at `git diff --cached` | The files are in the index until they are taken out. If the server stops in between, they look like the user's own staged files, and the next save publishes them |
| A private index for the commit | Right too, but we would build the commit ourselves, with its own hooks and races to keep up |
| `git add` of a folder minus the other repositories | Still a folder's name: open to a race, and to a name that is not UTF-8 |
| Leave it | Keys of another repository on GitHub. That cannot be taken back |

**Dissent:** more of our own code than `git add`. Limit of the race: a `.git` that comes into a folder between the look and the staging is missed, as before.

## Z2. While something is left out, no deletion is committed (C)
Ruled by CTO agent, 2027-01-01: each deletion that nobody staged waits as long as one new file is left out - the file can have moved to there, and a note that is gone from GitHub costs more than a deletion that comes late.
- It costs nothing to recognise: both lists are there already. A new file in the place of a waiting one, or of its folder, waits too, because git would drop the old one for it.
- **Limits:** a real deletion waits until the other repository is gone, or until the user or the agent commits it. In a fresh copy the file is back. A note that is moved into a *working* repository which git names as one entry still goes from GitHub, as on `main` today; its text stays in the history there. #15115, state 2, has to cover that.
- **Rejected:** to match the moved file by its name or content. It misses a move with an edit, and that is the harm.

## Z3. What counts as another repository (F, G)
Ruled by CTO agent, 2027-01-01: a folder with a `.git` that is not empty (a folder, a file or a link, also a broken one), a bare repository, or a folder that cannot be looked at - this is what can hold a user's other work.
- **F:** an empty `.git`, file or folder, no longer counts. git treats such a folder as an ordinary one, and so does `worktree-snapshot.ts`.
- **G:** names are handled byte by byte, so a name that is not UTF-8 is judged and saved. A bare repository has no `.git`; now it counts.

## Z4. One state no longer stops the save of everything else (I)
Ruled by CTO agent, 2027-01-01: fixed here - it is the same function, and each was one condition.
- A note removed with `git rm` is staged already, so nothing is done for it.
- A repository without a commit is left out and counted. The other notes are saved.

## Z5. Row J no longer depends on the clock (J)
Ruled by CTO agent, 2027-01-01: fixed here - the fixture cloned nothing and needed two commits in the same second. The copy's repository is now a clone of the recorded one.

## Z6. `isRepository` also asks for the commit and its folder list (AN15, DI-5, TS4-6)
Ruled by CTO agent, 2027-01-01: fixed here - 11 lines, and without them the step can turn a copy in which `git status` works into one in which it fails. A repository without a commit still passes.
**No action:** a repository with a submodule of its own that is broken (the other half of TS4-6). It needs three rare things at once, and `kb-sync.status-failed` tells us.

## Z7. The alert is in this PR (CPO 11b)
Ruled by CTO agent, 2027-01-01: `kb-sync-other-repository-left-out`, in this patch, not in a PR of its own - its detector exists, so nothing has to exist first, and a separate PR would add a queue without protecting anyone earlier.
- **Interval: 181 minutes.** It is free; 180 is taken, and Sentry refuses a second rule of the same shape and interval.
- **The trigger list is empty**, unlike `kb_sync_protected_fallback_failed`. With that one's triggers an open issue swallows all later events, which 11b excludes.
- **Two users in one window:** all share one Sentry issue, so the second one can be seen up to 3 hours later, or in the list of the runbook.
- **Census:** `alert-reference.json`, the count in the README (78 to 79), a part in the README, and a test that reads the `op` from the call in `session-sync.ts`.
- **After the merge:** the deploy and `apply-sentry-infra.yml` start from the same push. Look that the second one is green. If it fails, there is no alert.

OB18 and OB19 are settled by 11b. I did not change the daily check. The patch adds no tag for the user, so `hash-user-id` without `--sentry-tag` in 11c stays right.

## Z8. #15115
- **Size:** `Fix-Size: 450 lines / 16 files`. An estimate: the notice for the stale-work card, which is the same kind of thing, is named in 12 source files and 8 test files.
- **State 3 is no longer true.** New: "3. A folder after `git init` without a commit. Its files are in no automatic save. We get the same warning as for state 1."
- **Add to state 2:** "If the user moves a saved note into it, the next automatic save deletes that note from GitHub."
- **Add to state 1:** "Deletions wait too: a file that the user deleted stays on GitHub until nothing is left out."

## Z9. When new files are left out without the warning
For 11c, "What gives no warning":
1. **A working repository that git names as one entry**, as 11c says. Also `knowledge-base/` itself, if nothing in it belongs to this project yet, and also after the link to it is recorded.
2. Files that git ignores, files in a folder that git may not read, and every new file if the copy's config has `status.showUntrackedFiles=no`. The same on `main`.
3. A save that fails as a whole gives another warning: `op:auto-commit-pull`, `op:auto-commit-push` or `op:kb-sync.status-failed`.

Everything else that `stageKnowledgeBase` leaves out gives the warning. It comes at most once in 5 minutes per copy.

Please add to 11c, after "New files below it are in no automatic save.": "Files that the user deleted also stay on GitHub for so long." And: "If the number of files is very large, there can also be no other repository: the list of new files was too long to read."

**OB22, for the runbook, after that part:** "**The warning `kb-sync.status-failed`** (`feature:session-sync`). `git status` failed in this copy, so nothing in `knowledge-base/` is in an automatic save, and the next deploy can delete what is not committed. Ask the user to open a chat: their agent runs `git status`, repairs what it names and commits the notes."

## Z10. "Initial workspace" (AR6, second half)
Ruled by CTO agent, 2027-01-01: fixed here - it is a second automatic commit, with `git add .`, and a login whose `workspace_status` is not `ready` can run it on a workspace in use. The CLO's condition would not hold there. `provisionWorkspace` now commits only if the workspace has no commit yet. The same hole is on `main`.

## Z11. The rest

| Finding | Ruling |
|---|---|
| OB21 (text error code dropped) | Fixed: `ConnectedRepoGitError.code` |
| T21 (three parts without a test) | Fixed, see the mutants |
| S4 | Fixed: `ls-files` has one shape |
| DI-6 (`core.ignorecase`) | One line in ADR-358. git on Linux does not set it, and nothing is overwritten |
| UI19, OB20 | No action in the code. The CPO's 11b covers it |
| S2, S3, T24 | No action: style, or time only |

Nothing new to file.

## Sentences that change
**Y12**
- "directly before `git add`" becomes "directly before `git commit`".
- "every new file below a folder that has an entry named `.git` ... also a broken one (as X9)" becomes Z3.
- "a change or a deletion of a file that this repository already has there" becomes "a change of such a file; a deletion waits (Z2)".
- "The paths go to git as `:(literal)`" becomes "The names go to git through stdin".
- "Before the change that made them visible they were not saved either" is withdrawn. A note that somebody moved there was saved before.
- "it pages nobody" becomes Z7. "**Cost**" becomes the table below.
- The table "Who else takes the listing" gets a row: "`provisionWorkspace`: took it, in a commit of its own. Closed by Z10."
- "No issue to file" stays true for this rule. #15115 is the CPO's.

**Y3:** "git itself now answers that question: `ls-files` with the folder as the copy" becomes "git itself answers it: `ls-files`, and, if `HEAD` names a commit, whether the commit and its folder list are there".

**ADR-358, "Accepted".** In the patch. The item "If the saved work has files below a folder that is a git repository ..." becomes these four:

```text
- If the saved work has files below a folder that is a git repository of the user's here, recorded or not, they are written inside it. Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, also those that only its own `.git/info/exclude` names, and a commit by the user or the agent can take them.
- The automatic commit does not take new files of another git repository in `knowledge-base/`. It gives git exact file names only, never a folder, and of the new files only those with no other repository above them. Another repository is a folder with a `.git` that is not empty, also a broken one, or a bare repository. So one leftover `.git` in `knowledge-base/` keeps every new file there out of the automatic commit, until it is gone or the user or the agent stages the file. What this repository already has in such a folder is still committed. A repository that git names as one entry is recorded by its commit id only, as before, without a warning; one without a commit is left out.
- While the automatic commit leaves something out, it also leaves out every deletion that nobody staged, because the file can have moved to there. So a file that the user deleted stays on GitHub until then, and comes back in a fresh copy. One warning (`kb-sync.other-repository-left-out`) gives the number of both, and an alert of the same name e-mails us.
- If somebody sets `core.ignorecase` in the copy, an untracked file whose name differs only in case from a new file of the saved work stays on the disk, but `git status` no longer lists it, and no save takes it.
```

## For the CLO, one sentence each
- **Register:** "The automatic commit of `knowledge-base/` files takes no new file that lies in another git repository of the user's (a folder with a `.git` that is not empty, or a bare repository), also none that only that repository's own settings exclude, unless the user or the agent has staged it; of such a repository it records at most the id of its commit."
- **Audit:** "Since fix round 4 the automatic commit gives git only the exact names of files that it has checked, never a folder, and as long as it leaves something out it also takes no deletion to GitHub that nobody staged; the tests are `apps/web-platform/test/other-repository-not-published-real-git.test.ts` and, for the first commit of a new workspace, `apps/web-platform/test/workspace.test.ts`."
- **The limit, if the CLO wants it named:** a note that the user moves into a working repository of their own is deleted from GitHub by the next automatic commit, as on `main`.

## Measured
| | git 2.56.1 | git 2.47.3 (production image) |
|---|---|---|
| `other-repository-not-published-real-git.test.ts` | 27 of 27 | 27 of 27 |
| Sync and git-runner suites | 807 passed, none failed | one failed: "matrix 2b (TD-forge)", which fails on `main` too |
| `store-catch-up-real-git.test.ts` | 209 of 209 | 209 of 209 |

- **Red on `5cb7427d90`:** 21 of the 27, at least one for each of A to I, the two rows for AN15, and the row for Z10. J is a repair of a test, so it has no red row. `tsc` is clean, `git apply --check` too.
- **Mutants:** 23 edits of the new rule, one at a time, all red. Three had first stayed green. For two I added a check: a note that moves into a folder in its own place, where `git status` shows only the deletion, and a change of a note whose name is not UTF-8. The third was a condition without effect, and I removed it. The alert's test is red for another `op`, other triggers and another interval.
- **Sentry:** the contract tests, the reference gate, the create gate, the adoption guards and the census of Sentry queries pass.

Time for the staging, and the longest time in which the server did nothing else. The machine was under load from other sessions, except in the first column.

| | 2.56.1, load 5 | 2.56.1, load 20 | 2.47.3, load 28 |
|---|---|---|---|
| 3,800 files below 1,850 folders | 1.7 s, 18 ms | 19.4 s, 63 ms | 11.7 s, 50 ms |
| 40,000 files beside a broken `.git` | 0.75 s, 10 ms | 1.4 s, 33 ms | 0.9 s, 11 ms |
| 40,000 files, no other repository | 1.1 s, 41 ms | 1.8 s, 38 ms | 1.1 s, 17 ms |
| One changed file | 7 ms, 5 ms | 23 ms, 9 ms | 13 ms, 10 ms |

The first column is from before the limit of 1 MB per run. That limit came because one run of 5,000 names, 1,850 folders deep, took 11.9 s at load 38, which is too near to 30 s.

## Not verified
- One timing run ended with exit 128 from git in the case with 40,000 files, and I did not have its text. 25 repeats of that case and three more whole runs were clean. The cause is not known.
- The real GitHub, and the delivery of the e-mail. A `terraform plan` needs credentials; I ran `terraform fmt` and wrote the reference entry in the form of the existing ones, which the contract test compares with the rule.
- `test-sentry-alert-live-fidelity.sh` did not end within my time limit. Until then nothing had failed.
- A list over 64 MB: run by hand with the limit at 1 MB, and there is no row for it. A slow disk. The race itself.
