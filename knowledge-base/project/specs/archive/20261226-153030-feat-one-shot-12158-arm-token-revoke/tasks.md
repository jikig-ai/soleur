# Tasks: remove the unused Inngest arm token (#12158, PR #14722)

Plan: `knowledge-base/project/plans/archive/20261226-153030-2026-12-26-chore-inngest-arm-token-revoke-plan.md`. File numbers are the plan's. Export `PU_TIERB=0` for every local suite.

## 1. Red first
- [x] 1.1 File 9: `need`, `ARM` exemption, `arm-key-elsewhere`, rows m7, m38, m61 and m62, floors 125 and 115, comments. Suite red with the blocks present.
- [x] 1.2 File 10: expect `resource declaration: 0`. Suite red.
- [x] 1.3 File 8: two `INTENDED_DESTROYS` entries, `REPO_SCOPED_PRIV`, row 2j out, row g4-15 in, changelog lines.

## 2. Delete
- [x] 2.1 File 1: delete the two blocks, rewrite the comments, move `THE 403 PRECEDENT`.
- [x] 2.2 Files 2 to 7: comments only.
- [x] 2.3 Files 11 and 12: comments only.
- [x] 2.4 `terraform fmt -check`; the three suites green at 973/383, 125/115/19 and 39.
- [x] 2.5 Guard 2 rows 4 and 5 by hand; keep the output for the PR.

## 3. Records
- [x] 3.1 Files 13 to 15: runbooks, with the wording rule.
- [x] 3.2 Files 16 to 18: one dated entry each, at the end.
- [x] 3.3 Files 19 and 20: edit `model.c4`, then `render-c4-model.sh` and `c4-count-parity.test.sh`.
- [x] 3.4 Files 21 and 22: the CLO's exact sentences.
- [x] 3.5 PR body, as in the plan's `## PR Body`.
- [x] 3.6 Review fixes: every name of the token in the re-add check (rows m63 to m65, floors 128 and 118), one home for the live reads, corrected header history.

## 4. Before the merge (plan Phase 4)
- [ ] 4.1 Review, archive plan and spec, merge `main`; draft CI and the plan job done; `scripts/test-all.sh --affected` green on this head.
- [ ] 4.2 The PR plan adds exactly two deletes; every standing delete is shown to be out of reach.
- [ ] 4.3 Empty commit with `[ack-destroy]` alone on a body line, pushed. STOP: first typed go, for leaving draft (the plan has the command). Then checks green, SHA recorded, no further push.
- [ ] 4.4 The four `apply` jobs at `success`; queue read.
- [ ] 4.5 Go text to the operator. STOP: second typed go, with the exact command.
- [ ] 4.6 Repeat 4.4, run the command, read the queue again.

## 5. After the merge (plan Phase 5)
- [ ] 5.1 One commit in the push; the apply is in progress.
- [ ] 5.2 `0 to add, 0 to change, 2 to destroy`; the two addresses; `2 destroyed`.
- [ ] 5.3 Both names absent at GitHub and Doppler; `inngest-cutover-write` still listed; the tag run says `noop`.
- [ ] 5.4 Record on #12158, naming the cleanup PR as next; one plain closing message to the operator.
- [ ] 5.5 #12229: remove the label, then close as completed, before 2027-01-08.
