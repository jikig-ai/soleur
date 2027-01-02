---
title: CTO ruling on fix round 1 of PR #15091 (W1 to W8)
date: 2027-01-01
type: ruling
issue: 15006
---

# CTO ruling, fix round 1 at 724e141b4e (binding)
By the CTO agent. Where they differ, W1 to W8 win over V1 to V13. `SCU` is `server/store-catch-up.ts`.
Everything marked "ran" is in `/tmp/claude-1000/s/915028533335/scratchpad/cto-fix1/`: `scu.patch` and `iso.patch` (code, against 724e141b4e), `cto-cases.ts` (21 cases on the header of the real-git suite), `iso-cut.ts`, `shapes.sh` (plain git).

## W1. Work that no commit holds is deleted (E1). One rule replaces the special case. Amends V1

Ruled by CTO agent, 2027-01-01: one rule on what stands where the merge puts a file, instead of a second special case - the seat's fix closes its six rows, and I found three more shapes that it leaves open.

**Cause (ran, git 2.56.1 and 2.47.3, 44 shapes).** git checks the files that it overwrites or removes. It does not check two things when an incoming file or link takes the place of a folder: index entries below that place are dropped without a comparison with HEAD, and a `.git` in there is not seen. Then the whole folder is deleted.

| Exit 0, and content that no commit holds is gone | V1 | Seat's fix | Rule below |
|---|---|---|---|
| Recorded repository in the way, or around the file | closed | closed | closed |
| A staged new file or staged repository below (E1) | open | closed | closed |
| A staged **edit** of a file that HEAD has (`d/old`), the tip has `d` as a file | open | **open** (its filter is `A`) | closed |
| The same two, with the file deleted from the disk after `git add`: only the index has the content | open | closed for new, open for edits | closed |
| A folder with files that are **tracked here** and a `.git` of its own (`git init` in a tracked folder): its history is deleted | open | **open** | closed |

Refused by git itself, content kept: untracked, ignored, `add -N`, unstaged edits also with the assume-unchanged or skip-worktree bit, an untracked repository or linked worktree, a file where the tip has a folder, a link or file in place of a folder, sparse copies with an edited file. One other exit 0: with a sparse pattern, a staged file outside it leaves the folder but stays in the index. That is git's own sparse behaviour and nothing is lost; no change.

**The rule.** For every path where the saved work has a file or a link (`A`, `M`, `T`, new mode not `160000`): `local_change` if
1. a staged change, other than a deletion, lies below that path; or
2. a folder stands there on the disk, and something in it is not a file or link that HEAD has and the saved work deletes.

**Where.** In `deletionInTheWay`, which `forward` calls where it does today (after `operationUnfinished`, before `waitForLockFiles`). It replaces the line with `wasRepository && newMode !== "160000"` and the filter `MTD`. Exact code: `scu.patch`. In short:
- `diff-tree -r --raw` without a filter, and one new call `diff-index --cached --name-only --diff-filter=d <head>`; both with `-z --no-renames --ignore-submodules=none`.
- `aboveStaged`: every parent folder of a staged path. `committed`: the `D` paths whose old mode is not `160000`. `holdsMore(dir)`: walks the folder; true for the first entry that is no folder and not in `committed`.
- Per path that is not `D`: `if (newMode !== "160000" && (aboveStaged.has(path) || (found?.isDirectory() && holdsMore(path)))) return true;`. The `absent` check stays, for `M` and `T` only.

**Amended 2027-01-01, on the lead's measurement.** Ruled by CTO agent, 2027-01-01: point 1 holds for every `A`, `M` and `T` path, also with the new mode `160000`; the exemption stays for point 2 only - git exits 0 there and leaves a wrong index. The line is `if (aboveStaged.has(path) || (newMode !== "160000" && found?.isDirectory() && holdsMore(path))) return true;` and wins over the line above and over `scu.patch`.
- The lead measured with the real function that the staged content is gone. In plain git 2.56.1 with fewer flags I saw another end: `d/new` stays staged, but the new submodule `d` is missing from the index, so the next commit would take it out of the saved work. Both are reason enough to refuse. I did not look for the cause of the difference.
- **No shape is stopped for good, but moving the file is not enough** (ran): after `mv d/new kept` the index still has `d/new`, and point 1 refuses again, for a file, a link and a submodule. After `git rm --cached d/new` the saved work loads and `kept` stays. So the agent text needs, for the CPO: "If such a file is staged, it must also be taken out of the index, after a copy was kept; moving it is not enough." If the file is gone from the disk, `git show :<path>` gives the copy. "Uses for a file or a link" there becomes "uses for a file, a link or a submodule".
- **Tests:** the lead's row, and: staged file moved away only: `local_change`; then taken out of the index: `forwarded`.

**What changes for the user.** A recorded repository that the saved work only removes no longer stops the step: git keeps the folder (ran). V1 accepted that false stop, now it is gone. A clean folder that became a file is still loaded, and unrelated staged files too.
**Rejected:** "refuse every non-empty folder" (one line): a clean folder that became a file would stop the copy for good, and the agent would find no change to name. The seat's second check beside V1's: two rules, and two open shapes.
**Cost:** one local git call, and one `lstat` per new file. Runbook row `local_changes`: "changed files" becomes "changed, new or deleted files", because the list now has the new ones.

**Red tests.** Your six shapes (all green with the rule, ran). Add from `cto-cases.ts`: staged edit of a saved file; the same and a new file, deleted from the disk after staging; own `.git` in a tracked folder, with a file above it and at it. All red at 724e141b4e (ran). Must stay `forwarded`: a clean folder with odd names, a staged deletion below, an empty folder below. New: a recorded repository that is only removed is `forwarded` and its `.git` stays.
**Text.** Comment on `deletionInTheWay`: the two points of the rule. Comment on `merge()`: "..., except what lies where a file or a link takes the place of a folder, which `deletionInTheWay` looks for". ADR-358, "Why these checks", last two sentences: "git also deletes what is staged, and a git repository, in a folder whose place a file or a link takes. So that place may hold only what the last commit has." The table row: "a git repository of its own, or staged work, in a folder whose place the saved work gives to a file or a link".
**For the CPO (one clause):** the command in the agent text lists only repositories with mode `160000`. It misses a folder of tracked files with a `.git` of its own. Proposed: "or a folder with a `.git` of its own inside a folder that the saved work replaces". The way out in the text (move the content, keep the folder) works there too. "Or removes" can go.

## W2. What a failed merge leaves. Amends V2

Ruled by CTO agent, 2027-01-01: CQ6, UI9 and OB9 in code, CQ5, E2, SE10 and CQ7 as text - the code parts are three small changes without new state; the others need a second merge or a new marker for rare states in which nothing is lost.

- **CQ6, code:** `if (undo === "unknown") return behind("undo_unknown");` moves directly above the comment on the broken merge. Nothing is merged on either path. Test: killed merge, made current, taken back, more saved on top: `copy_behind/undo_unknown`.
- **UI9 and OB9 (lock), code:** in the catch of the merge, after the refusal texts:
  `if (/Unable to create '.*\.lock'/.test(stderr)) this.step = "git_lock_file"; else if (killed || signal || typeof exitCode(err) === "number") brokenMerges.set(this.copyId, tip);`
  The text is the same in 2.47.3, and for "File exists" and "Permission denied" (ran). Tests: `.git` not writable, and `refs/heads` not writable, during the merge: step `git_lock_file`, and the next start is `forwarded`. The three late locks: the same step.
- **OB9 (time), code:** `this.step = "checks_timeout"; this.remaining(); this.step = "merge";`. The new name is **`checks_timeout`**: the 20 s of the checks were used up, nothing was written. Test in `cto-cases.ts`, "OB9: time".
- **CPO variant B applies, with one correction.** "Nothing was written" is false for `HEAD.lock` and the lock of the branch: then the files and the index are written and only the branch has not moved (ran on both versions). The row `git_lock_file` says: "..., or appeared just before the merge, or could not be created. No file is half-written. Files of the saved version can already be there; the next chat finishes it." Its action stays. `checks_timeout` gets the first row of variant A.
- **CQ5, E2, text.** Comment in the catch: "git writes the files first and the branch last. Without its lock file it has written nothing, or the next merge finishes what it began, unless the saved work changed the same file again or made a file of a folder: that reads as a local change." ADR-358, in the bullet on a killed merge: "The same can happen after a merge that could not lock the branch, if the saved work then changes the same file again, or has a file in the place of a folder."
- **SE10, text**, same bullet: "A refusal whose text was cut off at the 120 s counts as a failed merge too."
- **CQ7, text**, same bullet: "While the store does not answer, or on a branch without a saved version, the step cannot report this, and the pull from GitHub runs."

## W3. Leases at shutdown (N1). Amends V5, rule 2

Ruled by CTO agent, 2027-01-01: text and one comment on #14713, no code here - a later release at shutdown touches the 8 s budget of every deploy, and belongs with the unfinished saves of #14713 (open).

Confirmed by reading: `index.ts` calls `drainCcQueriesForShutdown()` (each close starts `replicateAndReleaseCcWorktreeLease`, not awaited) and then `await releaseAllHeldLeases()`, which frees every row at once.
- **ADR-068:** "The other host gives up the lease only after its save, except when it shuts down: then it frees all leases at once, while last saves can still run." and under "Left": "... and a save that still runs while its host shuts down (#14713). The next start sees it."
- **Comment in `cc-dispatcher.ts`:** "another host gives up the lease after its save, except at its shutdown (ADR-068)".
- **#14713:** the same facts, and the proposal: release a row at shutdown when its running save has ended, within the 8 s.

## W4. A planted ref in a shared copy (N2). Amends V6, SE8

Ruled by CTO agent, 2027-01-01: text - the effect stays a card, inside one workspace, by somebody who can already change every file there; only our reason was wrong.

ADR-358: "a ref that somebody planted can keep or remove only the planter's own card" becomes "a ref that one member planted can keep or remove a card, in a shared copy also another member's. No work changes." The partial fix (delete symbolic refs) is rejected: it closes only one of the two directions.

## W5. A card without missing work (UI7, UI8). Amends V6 and OB6 of V12

Ruled by CTO agent, 2027-01-01: after a fetch that succeeded, `no_saved_version` runs `clearCard`, and the outcome stays `not_compared` - the card claims that something is missing, and the existing check can answer that. This is the form that the CLO approved.

- **Code:** a field `nothingSaved`, set to true only where `this.stored.get(branch)` is undefined in `fetchAndCompare`; in `finish`, `case "not_compared": if (this.nothingSaved) await this.clearCard(); return outcome;`. Exact code in `scu.patch`.
- **Not for the other ends of `not_compared`.** If the branch was switched between the phases, `clearCard` would skip the branch that is behind. A repository that the store does not have (`isFirstSessionStoreMiss`) is not a fetch that succeeded: the card stays and goes with the next clean save. One clause in the runbook.
- **The fresh clone does the same** ("or no store ref" in `ensure-workspace-repo.ts`). Saved work on a branch that is not here stays unannounced, as D5 accepts.
- **The WARN line `no_saved_version` stays**, and `store-catch-up-card-stays` follows if the card stays, as in CPO variant B. The AN3 test then expects both lines; this is the only existing test that changes (ran: 135 of 136 pass, and this one).
- **Tests:** unanswered check, then an answer, on a branch that was never saved: card gone. Nothing saved at all: gone. Store fails: stays. Rescue branch here: stays. `main` behind: stays (the AN3 test).
- **Also text:** the header of `git-data-markers.ts` and ADR-358, "`not_compared`, nothing happens": add "but a card goes if the store answered, has no saved version of the branch, and nothing else is missing".
- **UI8, text:** the clause of CPO 3b, and the same in the ADR's row for a filter or a hook.

## W6. The other runners (TS2-1, SE9, E3). Amends the last rows of `decision-challenges.md`

Ruled by CTO agent, 2027-01-01: fix `runIsolatedGitLocal` here, name the other three - its header promises a timeout as `code: -1`, and a held-files count of 0 is a false answer to the user.

- **Code:** `iso.patch`: `let child` before the call (a mock can call back at once), and `if (!err && outputWasCutOff(child)) return resolve({ ...fail(true), stderr: errText });`. For every verb: it writes only in its own directory, which is thrown away.
- **Test:** `iso-cut.ts`, red without the change, green with it (ran). 18 suites on and around this runner: 483 passed (ran).
- **Record:** "`SnapshotRepo.git` (`worktree-snapshot.ts`; not live, and its next call fails), `runGit` in `compound-promote-create-gates.ts` (our own repository) and the `ls-files` of `context-queries-hook.ts` (same answer as for a timeout) have the gap too and are not changed." Those effects I took from the seats.

## W7. The cause after an outage (AN6). No V row; adds to AN3 of V12

Ruled by CTO agent, 2027-01-01: text, no code - with the cause kept, the agent would send the user to clear a file and start a new chat while the store is down, and the card would stay. The CPO's new sentence already takes the false denial away.

ADR-358, beside the line on the warm chat: "After a store outage or an unanswered membership check the agent no longer knows of a local change that an earlier start found. The first start that reaches the store finds it again."

## W8. Can the agent remove a setting from the copy's git config? (CPO 3b)

Ruled by CTO agent, 2027-01-01: no; the sentence has to change - `.git/config` is write-protected in the agent's sandbox, also against the removal of an address rewrite.

- **Read, not run:** the installed SDK (0.3.354) names "the built-in mandatory write protections (.git/hooks, .git/config, ...)", and a switch "Allow writes to .git/config files (default: false)". `agent-runner-sandbox-config.ts` does not set it, and has `allowUnsandboxedCommands: false`. The file tools are refused by `gitCarrierMatch` (`permission-callback.ts`). ADR-050 and ADR-081 say the same. Not protected, by a learning of 2026-07-05: `.git/config.worktree`; a setting that stands there the agent may remove.
- **The saves: confirmed, with a limit.** `replicateUnderChain` calls `assertNoUrlRewrite` before the push. It refuses `url.*` and `remote.<address>.*`, not a hook and not a filter. The refused save writes `backup-pending`, so a deploy keeps the copy; disconnecting the repository deletes it.
- **Replace** "The user's agent can remove the setting in the chat, if the user agrees; if that does not work, open an issue and leave the copy." **with:** "The user's agent cannot remove the setting: git's config file is read-only for it. Open an issue and leave the copy. A deploy keeps it, because the refused save marked it `backup-pending`. Do not disconnect the repository."
- "a fresh copy would delete it" becomes "disconnecting the repository would delete it".

## Not verified
The real function on git 2.47.3 (only plain git ran there: run the W1 and W2 rows on it before the merge); W8 in a live sandbox; N1 by a run; a disk that ignores case; a full disk. `tsc` on the patched sandbox gave one error, for a file that my copy did not have.
