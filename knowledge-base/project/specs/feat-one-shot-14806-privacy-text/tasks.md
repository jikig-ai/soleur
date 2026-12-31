---
lane: cross-domain
issue: 14806
plan: knowledge-base/project/plans/2026-12-31-docs-privacy-text-unsaved-copies-plan.md
---

# Tasks: #14806 task 1b.16, privacy text (PR #15058)

Never set `WORKTREE_CARRY_UNSAVED`. Never close #14806. Details and commands are in the plan.

## 1. Documents

- [ ] 1.1 Fetch and merge `origin/main`.
- [ ] 1.2 `apply-text.py --date <today, UTC> --apply`, then commit.
- [ ] 1.3 The local checks of Acceptance Criterion 2.
- [ ] 1.4 Comment on #15006 with the fallback's date (2027-01-08 12:00 UTC) and command.

## 2. Records

- [ ] 2.1 Runbook: the gate for `true` names the start-date PR.
- [ ] 2.2 Archived `tasks.md`: tick 1b.16; add the start-date PR, 2027-06-30 and the "plan dropped" rule to 1b.17.

## 3. Read, review, merge

- [ ] 3.1 PR title with "advance notice", PR body, `## Changelog`.
- [ ] 3.2 CLO final read (B1), conditions 1 to 9 as changed by the supplement.
- [ ] 3.3 Note on #14811.
- [ ] 3.4 On the merge day: re-merge main, `--apply` with that date, commit, push, `--verify`.
- [ ] 3.5 Read the live setting (absent), then merge.
- [ ] 3.6 Read the three pages and the release note back; comment on #14806 and #15006.

## 4. Fallback, only if not merged by 2027-01-08 12:00 UTC

- [ ] 4.1 `apply-text.py --only-status-files`, with the plan's list of what not to change; live by 2027-01-12.
