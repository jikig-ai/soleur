---
title: "Pushing earlier changed what the remote branch means for every reader of it"
date: 2026-12-28
category: workflow-issues
module: soleur-work
tags: [git-push, remote-tracking-ref, affected-tests, secret-scan, shallow-clone, user-git-config, review-evidence]
related_issues: [14799]
related_prs: [14891]
---

# Learning: pushing earlier changed what the remote branch means for every reader of it

## Problem

The request was one small instruction: `soleur:work` pushes the feature branch after each commit. The push itself was the easy part.
Until then the first push came at review, so other code used `origin/<branch>` or `@{upstream}` to mean "what was there before this
work". After the change that ref holds the work itself:

- `affected-tests.sh` took `@{upstream}` as its base. Once the branch is pushed, the changed set is empty and the gate reports
  "no tests affected" for code that nobody tested.
- The Phase 4 entry guard counted commits beyond `origin/<branch>`. Zero became the normal answer and would have stopped the build.
- Phase 0.5 and other texts advised a rebase, which a pushed branch can only follow with a force-push.

A second group of defects came from running in other people's repositories. Each one was reproduced in a throwaway repository:

- In a shallow clone there is no merge base, so a configured secret scan was skipped and a test token was published.
- With `diff.relative` set, `git diff --name-only` hid a `.env` outside the current directory.
- `git rev-list --cherry-pick` treats an equal patch as "the content is still there", also after a revert. The merge advice then
  dropped a colleague's file.
- With `insteadOf`, git read `origin` at one address and pushed to another, so the answer came from the wrong repository.

## Solution

- `affected-tests.sh` never takes a ref that holds the commits under test as its base: not the same branch on any remote, and a ref
  that contains HEAD only when nothing else is left.
- The entry guard compares with the default branch and leaves planning files out.
- `push-after-commit.sh` asks the remote once for its default branch and its real tip, scans from there, and refuses instead of
  guessing when it cannot scan a range that has a configured scan. File names are listed commit by commit (`git log --name-only`
  with `--no-relative`), so a `.env` that a later commit removes is still refused.
- The merge advice appears only when every commit it would drop was made on this machine.

## Key Insight

- **Moving an event earlier is a change to every reader that used its absence as a signal.** Search for the readers of the ref, file
  or state before writing the change, and ask of each: what does it conclude now? Two of the three readers here failed silently,
  one with a green result.
- **Advice that a script prints is run as code.** Both rounds of data-loss findings were in the sentence that tells the reader to
  merge, not in the push.
- **"Cannot measure" needs its own answer.** No merge base, no `jq`, no scan setup and no `timeout` are four different states, and
  each had first been folded into a neighbour that let the push go on.
- **A dry run answers what reading does not.** One agent obeyed every printed line in a throwaway repository. All six states
  behaved, and it still found four sentences that a reader can take two ways.

## Known limits of the texts

The dry run found these; none lets a file out or loses work, so the reviewed text was left alone:

- The `.env` line says to take the file out of the unpushed commits, but names no command (`git reset --soft <last pushed commit>`,
  unstage the file, commit again). A `git rm` commit does not help: the push stays refused.
- "do what it asks" follows lines that ask nothing (an offline remote).
- "the first `not run` note" is part of the first line, not a second one.
- "item 4 governs that push" means item 4 of `standing-delegation.md` section 9.

## Session Errors

1. **Two new file listings in the script turned `changed-path-readers.test.sh` red.** Recovery: `--ignore-submodules=none` and
   `--no-renames`. **Prevention:** covered by that suite; run the repo-wide reader suites before the review panel, not after it.
2. **An inline test stub turned `fixture-relative-assert.test.sh` red.** Recovery: moved into a heredoc. **Prevention:** the same.
3. **`pre-merge-rebase.test.sh` lost one timing row under host load (601 of 602).** Recovery: rerun apart from the change.
   **Prevention:** none here; a timing row under load is not a verdict.
4. **`format-lint-gate.test.sh` fails on this machine because a tool manager's folder holds `gitleaks`.** Recovery: 80 of 80 with
   that folder off `PATH`. **Prevention:** none here; CI does not have the folder.
5. **The affected-tests gate hit its 40-minute limit and a suite was killed.** Recovery: the suites were run in parallel parts; the
   ones that were not run are listed in the PR text and run in CI. **Prevention:** none here; the host was at two to three times its core count.
6. **Hooks refused a push and a comment in one call, and commits in a repository named by a variable or made in the same command.**
   Recovery: push first in its own call; create the repository in one call and commit by literal path in the next.
   **Prevention:** hook-enforced; the refusal text names the repair.
7. **The QA check failed because the plan has no test scenarios and did not say so.** Recovery: the marker line in the plan.
   **Prevention:** write the marker when the plan is written, if the change has no browser or API flow.
8. **The backup work this replaces was first argued with an overstated risk.** Recovery: the owner asked whether it was needed, the
   decision record was corrected and the work postponed. **Prevention:** say what is lost and how often before proposing a cost.

## Tags

category: workflow-issues
module: soleur-work
