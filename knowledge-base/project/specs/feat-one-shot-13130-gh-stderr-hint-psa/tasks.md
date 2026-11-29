---
lane: cross-domain
issue: 13130
plan: knowledge-base/project/plans/2026-11-29-content-gh-stderr-hint-psa-thread-plan.md
---

# Tasks: #13130 PSA thread draft

## Operator constraints (verbatim)

- no production writes; do not touch the approval-queue flag; no edits under docs/ or legal docs; do not move the main ref (checked out in another worktree: no cleanup-merged, no `git fetch origin main:main`, no update-ref); a private security advisory's content stays private and is never named; no edits under plugins/soleur/, apps/web-platform/ or infra/ (they would start a deploy); re-read deploy pins right before arming a merge and check that deploy's state first. PR body says `Ref #13130` (not Closes): publishing is still owed; the issue stays open.

## Phase 1: Re-check

- [x] 1.1 `gh --version`; latest cli/cli release; open-PR `gh pr view` with and without agent variables; stop and report if the hint is gone

## Phase 2: Draft and check

- [x] 2.1 Write the distribution-content file from the plan outline (bare `channels:`, `publish_date: ""`, top comment)
- [x] 2.2 Run `soleur:marketing:fact-checker` on version (2.105.0 onward), command list (five, plan F5), agent-only scope (plan F2); cut what it cannot confirm
- [x] 2.3 Armed scratch copy: bun format test and `validate-tweet-draft.sh`; section lengths with `extract_section`
- [x] 2.4 Real file: `lint-distribution-content.sh`, in-repo bun format test, `isReadyDraft` false, `planPromotions` empty
- [x] 2.5 Wording greps (AC5)

## Phase 3: Pointer and ship

- [x] 3.1 Edit the two content-strategy.md rows naming Issue #13130 (path plus corrected hook)
- [x] 3.2 Diff-scope check (AC7, AC8)
- [ ] 3.3 PR body: `Ref #13130`, fact-check verdict, the corrected claim; comment the correction on #13130
- [ ] 3.4 Ship archives the plan and spec directory before PR-ready (`kb-archive` required check)
