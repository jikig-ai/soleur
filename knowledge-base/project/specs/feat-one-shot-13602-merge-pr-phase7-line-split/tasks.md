# Tasks: feat-one-shot-13602-merge-pr-phase7-line-split

Plan: `knowledge-base/project/plans/2026-12-08-chore-merge-pr-phase7-paragraph-line-split-plan.md` (the plan is the source of truth; row lists live in its phases).
Closes: #13602, #8348, #13673. Holds: every `gh pr merge` (incl. `--auto`) and `gh pr ready` on #13709 waits for the operator's own typed go naming the exact command.

## 0. Setup

- [x] 0.1 Re-check open PRs (incl. #13707) for overlap with Files to Edit.
- [x] 0.2 Baseline runs (foreground, `timeout`): ship-phase-7-poll-fixtures, arm-check-sites, ci-head-verdict, admin-merge-ready-wiring, concurrent-ship, `lint-skill-body-budget.py --base origin/main`, `pr-merge-poll.test.ts` -> measurements.md.

## 1. #13602 line split

- [x] 1.1 Scripted split of the merge-pr Phase 7 paragraph (14 breaks, 15 lines, rejoin assertion).
- [x] 1.2 `git diff --word-diff=porcelain` shows no word change; numstat `15 1`.
- [x] 1.3 Re-run the 0.2 set; counts equal baseline.
- [x] 1.4 Commit.

## 2. Doc and reference edits

- [x] 2.1 Item 1: clause once in risk-tier-and-fix-rounds.md; links from one-shot/SKILL.md step 3 and work-subagent-fanout.md.
- [x] 2.2 Item 2: row-selected-run floor bullet.
- [x] 2.3 Item 4: operator-constraints.md token scope.
- [x] 2.4 Item 8: postmerge `## Notes` Sharp edge bullet.
- [x] 2.5 Item 11: operator-holds.md section 2 (exit-2 row) planless hold (CTO C1).
- [x] 2.6 Item 6 docs: queue-mode.md no-sync extension.
- [x] 2.7 Item 3 docs: queue-mode.md + merge-queue-dequeue.md queued-watch filter (new lines).

## 3. Scripts and hooks (RED first, floors moved by exact counts)

- [x] 3.6 (first) session-state.sh `record_hold`/`read_hold`/`clear_hold` (CLI case + `holds` dir; ignores kill switch; existence check; key-collision refusal; `clear_hold` only after MERGED); pre-merge-rebase.sh session-hold arm before the main/master skip, keyed on the PR's `headRefName`, normalized-equality match, last 4 MiB of transcript; hook suites (main, parity, headless).
- [x] 3.7 one-shot/SKILL.md writer sentence (after worktree creation); worktree-manager.sh `cleanup-merged` calls `clear_hold`.
- [x] 3.1 required-absent-startup-failure.sh `--event merge_group` mode + rows.
- [x] 3.2 sync-pr-behind.sh standalone go-held arm + rows (needs 3.6): shared rules-read helper, BEHIND only, green == required > 0, golden outputs pinned first.
- [x] 3.3 go.md preamble lease (before cleanup-merged, file-exists check); postmerge Phase 1 acquire, Phase 7 release + `clear_hold`; go-session-gates row.
- [x] 3.3a eval-gate on a scratch copy of the edited go.md (`--candidate-file $SCRATCH/go.md`) -> `eval-go-verdict.json`; record path in session-state.md; then edit go.md.
- [x] 3.4 unkept-promise-hook CI-wait exemption (F8') + rows.
- [x] 3.5 deploy-arm fast-path skipped final + rows + mutation row.

## 4. #8348 rename-guard (last)

- [x] 4.1 RED rows TS-14, TS-15 (SKIP when absent), TS-16 (red on old guard, green on new), fail-closed rows, evil-merge resolution row.
- [x] 4.2 remerge + preflight in rename-guard.sh.
- [x] 4.3 Replace the stale ci-run-diagnosis.md bullet (folds in #13673).
- [x] 4.4 Commit; security-sentinel seat at review.
- [x] 4.6 AGENTS.rules.md `hr-menu-option-ack-not-prod-write-auth` body edit (F5 text), own commit, <= 600 B.

## 5. Verification and ADR

- [x] 5.1 New ADR (origin/main highest + 1).
- [x] 5.2 Combined-tree runs: changed suites, 0.2 set, guard-vacuity-floor, body-budget, lint-guard-contract, c4-count-parity, shellcheck; counts to measurements.md.
