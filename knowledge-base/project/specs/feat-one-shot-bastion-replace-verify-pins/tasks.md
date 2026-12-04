# Tasks: feat-one-shot-bastion-replace-verify-pins

Plan: `knowledge-base/project/plans/2026-12-04-chore-bastion-replace-verify-and-server-id-pins-plan.md`
Rulings: `decision-challenges.md` (R1-R6, CTO agent, 2026-12-04)

Constraints for every task: never SSH, never `git stash`, no `doppler run` (none is required, R6(c)),
`Ref` never Closes for #12867 #9421 #12008 #13489 #13504, and no bare `#N` in commit subjects.

## 1. Evidence (read-only)

- [x] 1.1 Fetch #13540's head `7add11fdb78f15fa4f28b52dd7044a487c96c14c` and grep its archived
  session-state.md for the `--status` (09:21 UTC) and `host-state.sh` (09:25:17 UTC) lines. Fall
  back to the #13540 PR body.
- [x] 1.2 Apply the R6(d) predicate. The row must read `fresh` and `observed`. `age_hours` must be
  at most 6. `uptime_s` must be at most (read time - 2026-12-04T08:19:10Z), the run's `createdAt`;
  the recorded read gives 76 <= 3,967. The read must be within 24 h of that time. The status must
  read `paused=false status=up`.

## 2. Headroom

- [x] 2.1 Use `git -C <repo> worktree add --detach` to create a scratchpad worktree at 85af3093c6.
  Run `bastion.test.sh` there with its output sent to a file. Require exactly 1 `budget: raw render`
  line and 0 `[skip]` lines, and record `terraform version`. Headroom is 32768 minus the stored
  size. Remove the worktree and the scratch directory.
- [x] 2.2 Post one comment on #12867 and capture its URL. It contains:
  - the 5.5 record: run, rehearsal, commit, READY time, server 178955730, fingerprint and IP;
  - the two reads, quoted and cited by SHA 7add11fdb7 and by #13540, with the R6(d) arithmetic;
  - one headroom figure labelled "fixture render", plus a sentence on the gap to #13376's 26,512 B
    figure, but only if the two differ;
  - a note that #13500 will move the figure;
  - follow-up #13562;
  - `Ref #12867`.

## 3. Doc edits

- [x] 3.1 expenses.md `Hetzner CPX12 (bastion)` row: insert the R1 `**REPLACED 2026-12-04:**` note
  after the BORN sentence, and set `last_updated: 2026-12-04`. Change nothing else.
- [x] 3.2 In the archived #13157 tasks.md, tick 5.4 and 5.5, each with a `Done 2026-12-04:`
  citation. The 5.5 citation includes the #12867 comment URL, so tick 5.5 only after 2.2 is done.
  The archived plan stays untouched.

## 4. Checks (pre-merge ACs)

- [x] 4.1 Added-lines census: run `git diff origin/main...HEAD -U0 -- . ':!knowledge-base/project/plans/'
  ':!*bastion-replace-verify-pins*' ':!knowledge-base/project/learnings/' | grep '^+' | grep 178730068`.
  Every line it prints is either the expenses note or a tick citation.
- [x] 4.2 Run `expenses-verify-by-check.sh` on the edited ledger and on a copy of the origin/main
  ledger, on the same day. The exit codes must match, `tail -n +2` of the outputs must match, and
  neither run may exit 2.
- [ ] 4.3 `git diff --name-only origin/main...HEAD` lists only the two edited files, the planning
  artifacts and compound's output.
- [ ] 4.4 PR body: the five `Ref` lines. `closingIssuesReferences` must have length 0.

## 5. Learning capture

- [ ] 5.1 `soleur:compound` captures two lessons from the end of #13536:
  - the `lint-skill-body-budget` failure: ship/SKILL.md was 94 B over the limit (run 47303262624),
    and the lesson is to run `--base origin/main` before pushing;
  - runner under-assignment slowed the merge queue (#13555).

  It extends or links the 2026-09-23 and 2026-09-22 learnings rather than duplicating them. Any
  skill change it proposes is filed as an issue.

## 6. Post-merge

- [ ] 6.1 If #13540 closes unmerged, a follow-up writes the bastion-host.md:135 state sentence:
  server 178955730, run 47296484060, READY 2026-12-04 09:19:54 UTC (R6(b)).
