# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-31-feat-bring-existing-copy-up-to-saved-work-plan.md
- Status: complete
- cto_spawns=0 (from the ruling gate; the three planning rulings are not counted)

run_health_dir: .soleur/runs/feat-one-shot-15006-store-catch-up-20261231T201753Z

### Errors
- git 2.47.3 (the app's version): the last batch of measurements ran on 2.56.1 only. The real-git tests must pass on 2.47.3.
- Not measured: what a killed merge leaves behind; S2 against the real store host; S1 against GitHub.
- Test-design, observability, performance and user-impact reviewers did not read the plan. User-impact runs at review.

### Decisions
- Network phase without a workspace lock (45 s), merge phase under both locks, only for a copy that is behind.
- An undo is never brought back and shows no card; recording it in the store is a separate issue.
- The GitHub token reads one repository; the SSH address is fixed on every store call.
- Three new alert reasons: copy_behind, copy_diverged, copy_update_failed.
- Cut: the event undo_kept, and the 60 s suppression of repeat alerts.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:gdpr-gate; agents CTO, CPO, CLO, spec-flow, architecture, simplicity, security

## Operator Constraints

- constraint: Binding changes C1 to C7: cto-ruling-pr-1b-2-review.md on main.
- constraint: WORKTREE_CARRY_UNSAVED is absent in production and must stay absent: report and true each need my typed go.
- constraint: Due 2027-01-12, and required before WORKTREE_CARRY_UNSAVED=true.
- constraint: Also dated: 14662 (2027-01-08) and 15069 (P1, 2027-01-15). After that: 1b.4, 1b.18, then 1b.17 of 14806.
