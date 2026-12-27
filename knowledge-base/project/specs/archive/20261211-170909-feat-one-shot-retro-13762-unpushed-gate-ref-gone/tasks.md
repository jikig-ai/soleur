# Tasks: unpushed gate after the remote branch is gone (proposal 12, #13762)

Plan pointer. The full plan lives on the sibling branch `feat-one-shot-retro-13762-guards-from-worktree`
(PR #13966): `knowledge-base/project/plans/2026-12-11-chore-apply-keyward-slice-b-retro-ready-guards-and-lane-plan.md`,
sections "Phase 8 — Unpushed gate after merge (P12)", "Guard 4 — unpushed gate after the remote branch
is gone", and Technical Ruling F5.

**Split (CTO ruling S1, 2026-12-11):** proposals 1-11 ship on PR #13966; proposal 12
(`unpushed-gate-after-merge-test`) ships here, on its own branch cut from `origin/main`. Neither PR waits
on the other. This PR loosens a merge gate and overlaps open #13456 (which will rewrite the same hook),
so it is kept small and can be reviewed or reverted on its own. Pending proposal 13916-04 (a)/(c),
which narrows the trigger grammar, is not applied here.

## Phase 8: Unpushed gate after merge (P12)

- [x] 8.1 `.claude/hooks/ship-unpushed-commits-gate.test.sh`: T-merged-1..5, T-merged-2a/b/c (one per
      inconclusive arm), T-live-3 (cwd explicit). The ls-remote shim accepts only the modeled argv
      and exits 64 otherwise. T9 is kept.
- [x] 8.2 `.claude/hooks/ship-unpushed-commits-gate.sh`: `MERGE_TRIGGER_CLASS=inconclusive` is set
      only at the three inconclusive sites (lexer rc 3, stdin-shell, rc-2 raw mention). Unset means
      definite. In the fetch-failure arm only, `ls-remote` classifies the failure, with `LS_RC=$?`
      captured on the next line. The header lists are updated.
