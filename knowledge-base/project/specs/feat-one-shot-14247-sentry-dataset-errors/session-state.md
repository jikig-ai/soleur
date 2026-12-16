# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-15-fix-sentry-events-dataset-plan.md
- Status: complete
- Plan artifact: complete (selector=branch; Session Summary arrived after the interrupt recovery check)
- run_health_dir: .soleur/runs/feat-one-shot-14247-sentry-dataset-errors-20261215T233606Z

### Errors
None. Non-blocking research limitation: no read-only Sentry credential was available, so positive `captureMessage`/`event.type:default` visibility remains optional post-implementation validation rather than a blocking gate.

### Decisions
- Census scope: migrate all 18 non-fixture executable organization `/events/` constructors on current `origin/main` — 16 error-event callers plus `cwv-field-rum-9178.sh` and `dashboard-cold-tiers-8978.sh`; project-scoped `/projects/.../events/` readers, test fixtures, documentation, and the unrelated Inngest `/v1/events/...` API remain out of scope.
- Migration semantics: use `dataset=errors` for error probes; use `dataset=spans`, `is_transaction:true`, `transaction`, and `span.duration` for the two performance probes while preserving supported `measurements.*` web-vitals fields and existing windows/order/verdict semantics.
- Test strategy: create `scripts/sentry-events-dataset-pins.test.sh` as the endpoint-anchored static regression suite, create `scripts/followthroughs/dashboard-cold-tiers-8978.test.sh`, update only the three behavior suites with exact incompatible fixtures, and explicitly register both new suites in `scripts/test-all.sh`.
- Branch/scope boundary: implementation must first sync/rebase onto current `origin/main` and preserve merged PR #14246; open overlap issues #7942 and #14072 are acknowledged but deliberately not folded into this bugfix.
- Artifact boundary: only knowledge-base planning artifacts were written; no product code or test files were modified during planning.

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- local repository census and GitHub/Sentry/upstream verification (sequential-fallback research execution disclosed in the plan)

## Work Phase

- Status: implementation complete; final review/ship verification in progress.
- Implementation commits on this branch include the caller migration, test harnesses/registrations, and `a45106652d test: keep sentry dataset pins shellcheck-clean`; inspect `git log --oneline origin/main..HEAD` for the authoritative ordered list.
- RED evidence was captured before caller edits: the new pins suite failed the two unmigrated spans rows for the expected missing `dataset=spans` / migrated-field reasons, while the focused behavior harnesses exposed the pre-migration request-shape failures.
- GREEN focused evidence on the current escalation-fix worktree: `sentry-events-dataset-pins: 192 passed, 0 failed, cases=192 (floor 192)`; `dashboard-cold-tiers-8978: 39 passed, 0 failed, cases=39 (floor 39)`; `cwv-field-rum-9178: 34 passed, 0 failed, cases=34 (floor 34)`; `sentry-issue-discover: 53 passed, 0 failed` (floor 53); rotate `cases=178 failures=0`; anthropic admin-key `All fixtures passed` with the curl-argv oracle floor at 16 rows.
- Additional affected suites green on this worktree: fresh-host boot trail `PASS (86 assertions, 0 failed)`, git-data rehearsal `194 assertions, 0 failed`, dispatch recovery sweeper `277 passed, 0 failed`, affected derive `139 passed, 0 failed`, orphan registration lint `orphan test suites: none`, and guard vacuity floor `32 passed, 0 failed`. The shard incremental dry-run reports zero moved/new/dropped rows after restoring both new floor rows to the generated 1740ms default.
- Final census green: 16/16 error caller files carry `dataset=errors`; 2/2 spans callers carry `dataset=spans`; neither spans caller carries `field=title`; dashboard carries no `transaction.duration`; project-scoped controls are unchanged.
- `bash scripts/guard-vacuity-floor.test.sh` is green (`32 passed, 0 failed`; 495 covered floors firing, deferred ledger closed).
- `bash scripts/test-all.sh --print-selection` completed green after a cold derive under heavy sibling load. It classified the runner diff as `registration-only` and printed `AFFECTED_SUMMARY selected=612 of=887 always_on=118 edge=494 fallback=none`; telemetry: `AFFECTED_DERIVE_CACHE state=on hits=394 misses=492 derived=1`.
- The oracle-specific affected-selection probe completed green: `bash scripts/test-all.sh --print-selection --paths=scripts/lib/sentry-curl-argv-contract.py` exited 0 with `AFFECTED_SUMMARY selected=215 of=868 fallback=none` and `AFFECTED_DERIVE_CACHE state=on hits=860 misses=7 derived=1`; the declared oracle edge selected both `scripts/sentry-issue-discover` and `scripts/anthropic-admin-key-6297` (selection bit 1). The pins suite row remained bit 0 for that oracle-only path because the scanner pins do not consume the runtime oracle.
- Prior scan gates on the earlier fix-round path list completed under both plugin-root and checked-out copies as `SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=9 rules=328 findings=11 scanned=8 unscannable=0`. The current escalation-fix path list has a preliminary checked-out-copy receipt `SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=7 rules=328 findings=8 scanned=5 unscannable=0`; the findings are the pre-existing anthropic/discover ShellCheck rows at shifted line numbers, not a SAST-clean or zero-finding claim. A final two-copy scan over the exact committed fix range remains part of the post-commit review evidence.
- The original reviewed panel head was `b525c5c8cbf63b15b765b022116fec581925f56f`; after upstream movement it was first rebased to `50909d04469a35a813e344d6b2f1ece45b65b710` and, after #14264 landed, rebased again to `5c5846aa1611e4dca5db1a0f87f76a62e57cca0d`. The current targeted fix range is `5c5846aa1611e4dca5db1a0f87f76a62e57cca0d..HEAD` and contains the scanner/test-hardening commits plus the sibling-arm completion commit.
- The bounded pre-push affected-test gate remains the only missing local evidence row at this checkpoint. `--capacity` continues to report sibling suites in the `feat-one-shot-14159-split-overcap-suites` worktree; per review guidance, do not kill that sibling run or race its lock. The remote `test` check on the prior draft head was red only because draft-light mode prints `draft: full battery owed at ready`; `deploy-script-tests (2/4)` on that same old head timed out in unrelated `apps/web-platform/infra/luks-monitor-install.test.sh` after 360s and must be re-evaluated on the new pushed head rather than assumed fixed or flaky.

## Operator Constraints


## Post-Planning Collision Re-probe

- Issue #14247 remains OPEN with no closing PR; linked and body-text PR probes returned no collision candidates.
- Anchor probe over the 24 planned files found shared-file overlap with open PRs #6778, #7390, #9051, #9640, and #13557. `pr-overlap-preflight.sh --mode start --files <planned files>` exited 13: overlap is by filename only at this stage, carry on and do not touch those branches; the edit check runs again before merge.
- Duplicate open-issue probe found #14247 plus non-duplicate contextual issues #10582 and #9178. Sentry-named worktree probe found only this branch plus the already-merged `feat-sentry-cost-consolidation` worktree; capacity probe reported `CAPACITY_OK measured_runs=0`.
