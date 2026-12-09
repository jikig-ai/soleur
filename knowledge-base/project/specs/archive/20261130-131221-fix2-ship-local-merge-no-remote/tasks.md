# Tasks — fix2-ship-local-merge-no-remote

Plan: `knowledge-base/project/plans/2026-11-26-fix-ship-local-merge-no-remote-plan.md`
Issue: ISSUE_PENDING (item 4). The plan's Output Contract is authoritative.

## 1. Setup

- 1.1 Confirm the ship SKILL.md byte ceiling (`plugins/soleur/test/skill-body-budget.json`) and current size.
- 1.2 Re-probe the next free ADR ordinal across all `origin/*` refs (ADR-335 at plan time).

## 2. Tests first (RED)

- 2.1 Write `plugins/soleur/test/ship-local-merge-no-remote.test.sh` covering every Test Scenario (detect, headless, interactive yes/no, bare, parked, default moved + sync, review evidence + regex parity, in-progress, dirty overlapping file incl. `merge.autoStash`, rebase/bisect elsewhere, refusals, already merged, draft-pr, overlap, floor, wiring pins); EXIT trap before sourcing test-helpers; `git_fixture_env`; recording `gh` stub; anti-vacuity floor.
- 2.2 Classify the suite in `scripts/lib/test-affected-paths.sh`; `git add` it.
- 2.3 Overlap suite: configured `origin` in `repo_base()` and `REPO_B`; grammar regex accepts ` skipped=no-remote`; a zero-remote row.
- 2.4 Run the suites and confirm they fail for the right reasons.

## 3. Implementation (GREEN)

- 3.1 `plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh` (`detect`, `merge`) per the Output Contract.
- 3.2 `worktree-manager.sh` › `create_draft_pr()` zero-remote arm before `gh pr list`.
- 3.3 `pr-overlap-preflight.sh` zero-remote arm (own `printf`, guarded); `references/pr-overlap.md` grammar line.
- 3.4 `completion-floor.sh` base resolution + `check_ship()` zero-remote arm; `lib/completion-floors.ts` `local-merge` id.
- 3.5 `references/no-remote-local-merge.md` (entry, base rule, phase table, script rows, mode predicate, question, outcome table, sync rule, layouts, floor).
- 3.6 ship SKILL.md: `## No-Remote Local Merge` section before Phase 0; shorten the Register bullet (keep its trigger); measure net bytes ≤ 0 and run `python3 scripts/lint-skill-body-budget.py`.
- 3.7 ADR via `soleur:architecture` (ship local merge when no remote).

## 4. Verification

- 4.1 New suite, overlap suite, `completion-floor.test.sh`, `c4-count-parity.test.sh`.
- 4.2 Mutation checks for Guard 1/Guard 2 rows (mutate a throwaway copy, never the committed file in place).
- 4.3 Default affected gate `bash scripts/test-all.sh`.
