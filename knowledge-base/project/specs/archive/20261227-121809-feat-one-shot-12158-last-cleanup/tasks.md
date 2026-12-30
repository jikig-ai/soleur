# Tasks: remove the leftovers of the destroyed Inngest arm token (#12158, PR #14793)

Plan: `knowledge-base/project/plans/archive/20261227-121809-2026-12-27-chore-inngest-arm-token-last-cleanup-plan.md`. File numbers are the plan's. Export `PU_TIERB=0` for every local suite.

This file is archived before CI's full run and the merge. The boxes still open are confirmed on PR #14793 (CI, the local infra shard, the mint dry-run) and
on #12158 (after the merge).

## 1. Red first
- [x] 1.1 File 3: drop `ARM_TARGET`, add the new row, correct the header and the OK message. Suite red, naming `apply-web-platform-infra.yml`.

## 2. Delete
- [x] 2.1 File 1: the two `-target` lines. File 2: the two census entries.
- [x] 2.2 Files 12 and 13 with `git rm`; files 4, 5 and 6: the registrations.
- [x] 2.3 File 3: `MIN_ASSERTIONS=88` from the measured count, with its changelog line.

## 3. Text
- [x] 3.1 Files 4 (the #12738 comment), 7 and 8: comments only.
- [x] 3.2 Files 9 and 10: runbooks. Keep the phrase "Removal of the arm token".
- [x] 3.3 File 11: item 5 of the learning.

## 4. Check
- [x] 4.1 Scope suite 88/0 (2.5 min), census 973/0 (5.3 min), guard-vacuity floor 32/0 (4.5 min): at most three at once.
- [x] 4.2 Target parity 622/0 (73 s), preflight 128/118, shard manifest 54, shard totality 63, orphan lint (over 100 s), exec bit, predicate parity, #12738 probe suite, follow-through sweeper 382/0 (in the worktree, not in a clone).
- [x] 4.3 After the commit and `git fetch --tags origin`: `mint-inngest-bootstrap-tag.sh --dry-run` prints `result=noop`. The grep criteria of the plan.
- [ ] 4.4 CI's required `test` check on the pushed head decides the rest (the affected gate selects every suite, because `test-all.sh` changed).

## 4b. Review round (panel of 10 at `6d4201424d`, CTO rulings R1 to R5)
- [ ] 4b.1 A12-arm-token refuses both names; two rows on one neutral anchor; `mut_row` no-op control; `MIN_ASSERTIONS=89`, measured.
- [x] 4b.2 ADR-282 line, LUKS runbook marker, tier runbook, #12738 header, preflight comment, learning source.
- [ ] 4b.3 `sole-copy-drift-check.test.sh`, `inngest-redis-luks-import-rehearsal.test.sh`, preflight suite; mint dry-run on the new commit.

## 5. Merge (ordinary, under the five conditions)
- [ ] 5.1 Review; archive plan and spec; PR body with `Ref`, the `.tf` remark, the overlap with #14706 and the residual.
- [ ] 5.2 Read the newest push apply, the merge queue and every workflow of the concurrency group (the `git grep` in plan phase 5). Commit messages and PR body print `clean`.
- [ ] 5.3 Merge with `--match-head-commit`.

## 6. After the merge
- [ ] 6.1 Push apply 0/0/0 in both stages; image-tag run `noop`.
- [ ] 6.2 Record on #12158, with the `.tf` remark for the next PR that edits that file. The issue stays open.
- [ ] 6.3 Remove the directive line from the body of #12229.
- [ ] 6.4 Note on #12738: its probe message says to remove the `-target` line with the resource; the `.tf` text and census row G4c say to keep the line until the destroy is proven.
