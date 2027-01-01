---
title: CTO ruling on fix round 2 of PR #15091 (X1 to X8)
date: 2027-01-01
type: ruling
issue: 15006
---

# CTO ruling, fix round 2 at 56e6eb71c3 (binding)
By the CTO agent. Where they differ, X1 to X8 win over W1 to W8, V1 to V13 and `cto-ruling.md`. `SCU` is `server/store-catch-up.ts`.
In `/tmp/claude-1000/s/915028533335/scratchpad/cto-fix2/`: `scu.patch` (all code of this ruling), `cases.ts` (22 cases on the header of the real-git suite), `map.mjs` (the seat's map, with more states and random pairs of states).

## X1. git drops what no commit holds (F1, F2, SE12, SE13, SE15, SE16). Replaces the rule of W1

Ruled by CTO agent, 2027-01-01: one overlap rule for the index and one for the disk, derived from what git touches and not from shapes that we met - each list so far was the shapes somebody had tried.

**Why it closes the class.** A fast-forward changes only the paths that differ between the two commits (`changed`), and what lies above or below them. What stands exactly at such a path git compares. Around it, it does not always. So we look around every one of them, also around those that the saved work deletes.

**The rule.** `local_change` if
1. **Index:** above or below a `changed` path something is staged, other than a deletion, that the saved version does not have in the same form; or
2. **Disk**, for a `changed` path:
   a. HEAD has a repository there, and a file or a link stands in its place or in the place of a folder above it; or
   b. the saved work writes the path, HEAD has it, and it is missing here or is of another kind (as before); or
   c. the saved work has a file, a link or a new submodule there, a folder stands there, and it holds more than files that the saved work deletes and empty folders (X3, X4).

**What it replaces:** `aboveStaged` for incoming paths only, the `160000` exemption in the walk, the filter by letter, `absent`, and the block for sparse copies with its `ls-files -t` (X2). Net: 15 lines more, and one more local git call (`diff-index` against the saved version).
**"That the saved version does not have"** is needed: a lock that came too late leaves the index at the saved version. Without these words a file that became a folder would then read as the user's change.

| Option | Recurring cost | Later effect |
|---|---|---|
| Leave it | none | silent loss in 87 of 3,503 cells |
| (a) the seats' patches | same as chosen | four conditions per shape; the next shape is open again, and both leave F4 open, one of them sparse copies too |
| (b) git as judge on a copy of the index | a copied index, an env path in the runner, two more calls | closes the index only; the disk needs the same rule anyway |
| **Chosen** | one local git call | new stops without harm, see below |

**Ran, with the patch.** "Harm" is anything lost on the disk or in the index, a wrong index, or a refusal text that we do not know.

| Run | git 2.56.1 | git 2.47.3 |
|---|---|---|
| Map, 3,948 cells ran | 0 harm | 0 harm |
| Random pairs of states, other seeds | 0 of 3,082 and 0 of 4,089 (*) | 0 of 3,052 |
| Real-git suite and `cases.ts`, real function | 182 of 182 | 182 of 182 |

(*) This run was before rule 2a had "or of a folder above it"; it had no harm but SE16's text. Control: the code at 56e6eb71c3 on the same pairs has 128 findings. On that code 18 of the first 21 cases are red.

**New stops without harm (accepted, each gives a card).** Staged content that only the index has, where the saved work only deletes. A file in the place of a recorded repository that the saved work only removes. Files staged in the place of such a repository. A saved folder that holds a repository and becomes a submodule.
**Left.** Two states at the same moment as the merge (X6). Files that the saved work puts inside a repository of the user's (F5, X7). Not in the map: `core.ignoreStat`, `core.symlinks=false`, attributes, a split index, a disk that ignores case, a folder named `.git` that is no repository.

**Tests:** all of `cases.ts` (X1 rows: staged folder for a deleted, renamed or replaced file; index-only file above; staged repository above; file or link for a recorded repository; SE16; and the two that must load).

## X2. Sparse copies (SE14). Replaces the sparse part of Q6b and W1

Ruled by CTO agent, 2027-01-01: refuse every copy with `core.sparseCheckout` on, as `copy_behind/filter_config`, and delete the special case - git's own protection of untracked files is off there, and nobody can make such a copy in the product.

- **Ran:** with `.git/config` mounted read-only, as the agent's sandbox has it (W8), `git sparse-checkout set` and `git config core.sparseCheckout true` both fail, and the setting stays off. No server code sets it (grep).
- **Cause:** `filter_config`, because it is a setting that the agent cannot change, and its text ("wait for us") is right. `local_change` would send the user to look for a file. A card at every start is acceptable here; the way out is a fresh copy.
- **Where:** `isSparse()`, before `deletionInTheWay`, so that a file that git left out is not reported as the user's change. Only for a copy that is behind.
- **Tests:** two rows in `cases.ts`. Delete "not when a sparse checkout leaves the file out" and "a file that a sparse checkout holds and the user deleted": these are the only existing tests that change.

## X3. An untracked file below a new submodule (F4). Takes back the exemption in W1's amendment

Ruled by CTO agent, 2027-01-01: refuse - afterwards `git status` is empty and no save can take the file, so a later deploy would delete it without a notice.

Not refused: the path was a submodule before, or a repository of its own stands there (git still shows it). Cost: ignored leftovers in the folder stop the copy too. Tests: F4 twice, and "a repository where the saved work has a submodule stays".

## X4. The walk (SEC4, PERF-9)

Ruled by CTO agent, 2027-01-01: bound it by a count, but relative: the number of files that the saved work deletes, plus 10,000; above that the folder is in the way - a fixed count would stop a clean large folder for good.

Ran: 100,000 empty folders beside 50,000 saved files: 0.27 s without a timer tick (was 2.7 s for the folders alone). A clean folder of 50,000 files that became a file still loads, 0.2 s. W1's cost line gets "and, where a folder is replaced, one read per folder and one `lstat` per entry". Test: 10,001 empty folders.

## X5. The list (F3, PERF-8) and git's texts (SEC5, SE16)

Ruled by CTO agent, 2027-01-01: `--abbrev=4`, and tie the lock pattern to `/.git/` - both are one word, and no code reads the ids.

- **New limit, measured:** 110,000 new files with paths of 59 characters pass (9.9 MB), 120,000 do not. **Runbook, row `local_changes`:** "More than about 67,000" becomes "More than about 110,000". Test: 36,000 files with long paths.
- **SEC5:** `/Unable to create '.*\/\.git\/.*\.lock'/`. git refuses a tree with a path part `.git`, so no saved name can look like it. The existing tests for the three late locks and for a `.git` or `refs/heads` that cannot be written pass with it on both versions. Test: SEC5 in `cases.ts`.
- **The refusal texts stay as they are.** A crafted name can give `local_change` for a merge that failed; it must be made on purpose, and nothing is lost.
- **SE16** is closed by rule 2a, not by a text: the answer is `local_change` before the merge.

## X6. Work staged between the check and the merge (SEC7). Amends the order of V1, W1

Ruled by CTO agent, 2027-01-01: wait for the lock files first, and write the rest in the ADR - a lock there means that another git is at work, which is exactly when something gets staged.

It stays after `operationUnfinished`, so that parked edits are still pinned when a lock is stale. Test: SEC7 in `cases.ts`.

## X7. F5 and T12

Ruled by CTO agent, 2027-01-01: F5 is one line in the ADR, T12 is a test - F5 loses nothing; the flag still matters, for a repository that only the index has.

T12's case as the seat wrote it is green without the flag, because X3 stops it first. The case in `cases.ts` removes the folder and is red without the flag (ran).

## X8. One last check by one fresh reviewer

Ruled by CTO agent, 2027-01-01: yes, nothing speaks against it - under three conditions.
1. `SCU` is `scu.patch` byte for byte. Any other change in `deletionInTheWay`, `isSparse` or `forward`: run `map.mjs` again, plain and with `PAIRS=4500 SEED=<new>`, on both git versions, and expect `of these with a finding 0`. `map.mjs <source> <empty work folder> plain <out.json>`; about 150 s each.
2. The full suite, type check and CI are green. I ran only the six suites around this step.
3. The reviewer attacks the premise of X1 ("git changes only these paths and what lies above or below"), not the list of shapes, and reads the CPO's new clauses against it.

## ADR-358, exact changes
1. Old: "and a lock file before a filter." New: "an unfinished git operation before a lock file, a lock file before a sparse copy, a sparse copy before every other local change, and that before a filter." (The start of the sentence stays.)
2. Row `local_change`. Old: "a git repository of its own, or staged work, in a folder whose place the saved work gives to a file or a link; staged work also where it is a submodule". New: "staged work above or below a path that the saved work changes or deletes, unless the saved work has the same; a file or a link where a recorded repository was; anything unsaved, or a git repository, in a folder whose place the saved work gives to a file, a link or a new submodule".
3. Row `filter_config`. Old: "The copy's config names a filter or a hook, rewrites an address, or cannot be read in time." New: "The copy's config names a filter or a hook, makes the copy sparse, rewrites an address, or cannot be read in time."
4. "Why these checks". Old: from "git also deletes what is staged, and a git repository, in a folder whose place a file or a link takes." to "and the next commit would remove it." New: "git changes only the paths that differ between the two commits, and what lies above or below them, and around them it does not always look: it drops staged work, and deletes a folder with the git repository in it. So the step looks around each of these paths, in the index and on the disk. A new submodule would hide the files in its folder from git, so they stop the step too. In a sparse copy git overwrites an untracked file, so such a copy is refused; the agent's sandbox cannot make one."
5. Accepted. Old: "What that conversation changes during or after the merge is not protected." New: "What that conversation changes from the check on is not protected."
6. Accepted. Delete: "In a sparse copy, a deleted file inside the pattern that also has git's skip bit can come back." Add: "If the saved work replaces a recorded repository by files below its name, they are written inside the repository that is here. Nothing in it changes." and "A folder with more than 10,000 entries beside those that the saved work deletes counts as in the way."

Runbook, row `filter_config`: "names a filter (often Git LFS) or a hook" becomes "names a filter (often Git LFS) or a hook, makes the copy sparse (`core.sparseCheckout`)".

## For the CPO: states that the agent text does not name yet (`local_change`)
1. A staged file below a name that the saved work **deletes** or renames (today: only names it uses).
2. A staged file that only the index has, **above or below** such a path. The way out: `git show :<path>` into a copy, then `git rm --cached <path>`.
3. A file or a link where the last commit has a git repository, or where a folder above it was.
4. **Any** unsaved file, also an ignored one, in a folder that becomes a git repository (today: only a staged one), and a `.git` below such a folder: the command has to look at the mode `160000` too.
5. A folder with more than 10,000 empty folders. Rare; may be left out.

The sparse copy needs no clause: the text of `filter_config` fits.

## Not verified
The full suite and CI. A real disk with a cold cache. A live sandbox (the read-only config was made with `bwrap`). A session-end save after F4.
