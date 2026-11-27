---
title: ship finishes with a local fast-forward merge when the repository has no git remote
status: active
date: 2026-11-27
---

# ADR-331: ship finishes with a local fast-forward merge when the repository has no git remote

## Context

`soleur:ship` ended every run through GitHub: push, pull request, CI, merge queue, merge poll. In a
repository with zero git remotes none of that exists, so a reviewed branch stayed unmerged while
remote-only steps (the one-shot draft PR, the overlap check, push, PR polling) failed one after
another, and several earlier gates that diff against `origin/main` passed vacuously. The default
branch may be checked out in the main working tree, in another linked worktree, or nowhere at all
(a bare root, ADR-099), so "just merge it" is not one operation. Plan:
`knowledge-base/project/plans/2026-11-26-fix-ship-local-merge-no-remote-plan.md` (its Output
Contract is the line-level contract; the technical forks were ruled by the CTO agent).

## Decision

A repository with **zero** remotes takes a second ship termination mode; any repository with a
remote (including one with no `origin`) keeps the existing path unchanged.

- `plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh detect` decides the mode and resolves
  the base once (`SHIP_REMOTE=none base=<name>`): a bare root's HEAD (read from the config file,
  ADR-173), else the one of `main`/`master` that exists, else `init.defaultBranch` only to break a
  `main`+`master` tie; otherwise it fails closed and names `git config init.defaultBranch`.
- `merge` **only fast-forwards** and never commits. If the default branch moved, it refuses (exit 4)
  and the skill syncs the default into the feature branch in ship's own worktree, re-runs the tests,
  and retries once; any conflict aborts and stops. What lands on the default branch is therefore
  exactly the tree that was reviewed and tested. Squash and `--no-ff` were rejected (they create an
  unreviewed commit on the default branch and break the ancestry check).
- The write is chosen by layout: a checked-out default branch is moved with
  `git -C <checkout> merge --ff-only --no-autostash` after an in-progress-operation check of that
  checkout (autostash could leave conflict markers in the user's tree); a default branch checked out
  nowhere is moved with `git fetch . refs/heads/<feature>:refs/heads/<default>`, whose built-in
  refusal covers a branch checked out, rebased or bisected in any worktree — verified by fixtures on
  git 2.47, so that path refuses on older git. This replaced an `update-ref` compare-and-swap plus a
  hand-written cross-worktree probe.
- Review evidence is the script's own precondition (no CI exists to catch its absence): Phase 1.5
  Signal 2 on `refs/heads/<default>..HEAD`, pinned for parity with `.claude/hooks/pre-merge-rebase.sh`.
  It is a boolean that a review ran (ADR-127), not a binding to the reviewed tree. There is no
  override flag.
- Headless runs merge; interactive runs ask first; either way the one `LOCAL-MERGE:` line says what
  happened, with a layout-aware undo. The branch and worktree are left in place.
- Remote-only steps print one `SKIPPED (no git remote): <label>` line; `worktree-manager.sh draft-pr`
  and `pr-overlap-preflight.sh` (`skipped=no-remote`) short-circuit before their first remote touch.
- The completion floor (ADR-330) resolves its base from `detect` for every phase, and its ship check
  with zero remotes passes only when the branch is contained in the default branch, is not that
  branch, and has no uncommitted tracked changes. A floor record file was considered and cut: it only
  changed the verdict for a zero-commit branch, which has nothing left unshipped. A decline halts the
  floor truthfully and must not be retried.

## Consequences

- A local-only founder can finish the full lifecycle; the outcome is one auditable line.
- In this mode there is no CI, no merge queue and no GitHub merge record; review evidence is the only
  pre-merge gate, and it is a boolean. Phase 4 cannot defer to "CI is the gate".
- `cleanup-merged` does not reap a locally merged worktree (it needs a fetch); the merged line names
  the cleanup instead. Repositories with remotes but no `origin` are unchanged (out of scope).
- The fetch-path git floor (2.47) may refuse on older platform git (e.g. Apple git 2.39) until the
  same fixtures are proven there.
- No C4 change: the `engine -> github` edge stays true where a remote exists, and the mode adds no
  actor, external system, container or access relationship.
