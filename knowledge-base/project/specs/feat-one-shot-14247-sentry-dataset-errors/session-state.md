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
- GREEN focused evidence on the PC-1 candidate head: `sentry-events-dataset-pins: 220 passed, 0 failed, cases=220 (floor 220)`; `dashboard-cold-tiers-8978: 39 passed, 0 failed, cases=39 (floor 39)`; `cwv-field-rum-9178: 34 passed, 0 failed, cases=34 (floor 34)`; `sentry-issue-discover: 59 passed, 0 failed` (floor 59); rotate `cases=178 failures=0`; anthropic admin-key `All fixtures passed` with the curl-argv oracle floor at 22 rows.
- Additional affected suites green on this worktree: fresh-host boot trail `PASS (86 assertions, 0 failed)`, git-data rehearsal `194 assertions, 0 failed`, dispatch recovery sweeper `277 passed, 0 failed`, affected derive `139 passed, 0 failed`, orphan registration lint `orphan test suites: none`, and guard vacuity floor `32 passed, 0 failed`. The shard incremental dry-run reports zero moved/new/dropped rows after restoring both new floor rows to the generated 1740ms default.
- Final census green: 16/16 error caller files carry `dataset=errors`; 2/2 spans callers carry `dataset=spans`; neither spans caller carries `field=title`; dashboard carries no `transaction.duration`; project-scoped controls are unchanged.
- `bash scripts/guard-vacuity-floor.test.sh` is green (`32 passed, 0 failed`; 497 covered floors firing, deferred ledger closed). Post-cap ratchet evidence: `tests/scripts/test-trio-baseline-census.sh` `685 passed, 0 failed`; `plugins/soleur/test/fixture-relative-assert.test.sh` `63 passed, 0 failed` after refreshing its equality baseline for the new scoped mutant writes; `scripts/test-affected-kb-consumers.test.sh` `32 passed, 0 failed` after baselining the three static-text one-hop rows.
- Historical selection evidence at an earlier registration-only head: `bash scripts/test-all.sh --print-selection` completed green after a cold derive under heavy sibling load and printed `AFFECTED_SUMMARY selected=612 of=887 always_on=118 edge=494 fallback=none`; telemetry: `AFFECTED_DERIVE_CACHE state=on hits=394 misses=492 derived=1`. After the later declared-edge addition for the anthropic oracle dependency, the current whole-branch print-selection honestly reports `AFFECTED_FALLBACK reason=runner-changed` instead; do not cite the 612-row selection as current-head evidence.
- The oracle-specific affected-selection probe completed green: `bash scripts/test-all.sh --print-selection --paths=scripts/lib/sentry-curl-argv-contract.py` exited 0 with `AFFECTED_SUMMARY selected=215 of=868 fallback=none` and `AFFECTED_DERIVE_CACHE state=on hits=860 misses=7 derived=1`; the declared oracle edge selected both `scripts/sentry-issue-discover` and `scripts/anthropic-admin-key-6297` (selection bit 1). The pins suite row remained bit 0 for that oracle-only path because the scanner pins do not consume the runtime oracle.
- Parser/oracle equivalence sweep for the post-cap shared-parser change: all 20 compliant manifest producer rows scan rc 0 under both the pre-fix and post-fix scanners; focused prior-panel curl/config/reachability/producer-rewrite mutants intentionally move from old rc 0 to new rc 1; the compliant runtime oracle argv remains accepted. Artifact: `.soleur/runs/feat-one-shot-14247-sentry-dataset-errors-20261215T233606Z/postcap-equivalence-sweep.md`.
- PC-1 parser equivalence sweep for the sibling non-exact producer expansion fix: all 20 compliant manifest producer rows remained rc 0 under the PC-1 scanner, while direct, sentry-issue (including a host-selection alternative), dispatch-fetch, rotate-loop, and intermediate-laundering sibling rewrite mutants intentionally move from old rc 0 to new rc 1. Artifact: `.soleur/runs/feat-one-shot-14247-sentry-dataset-errors-20261215T233606Z/pc1-equivalence-sweep.md`. The runtime argv oracle boundary is unchanged and host pinning is not silently claimed by that per-invocation oracle.
- PC-1 cumulative scan gates over `5c5846aa1611e4dca5db1a0f87f76a62e57cca0d..HEAD` completed under both the independent plugin-cache copy and the checked-out copy as `SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=10 rules=328 findings=11 scanned=8 unscannable=0`; a second checked-out-copy receipt was byte-equivalent. The 11 rows are pre-existing ShellCheck rows in `fresh-host-boot-trail.sh`, `anthropic-admin-key-6297.test.sh`, and `sentry-issue-discover.test.sh`; the two TSV baseline files are outside the source/shell scan kinds. This is not a SAST-clean or zero-finding claim.
- The original reviewed panel head was `b525c5c8cbf63b15b765b022116fec581925f56f`; after upstream movement it was first rebased to `50909d04469a35a813e344d6b2f1ece45b65b710` and, after #14264 landed, rebased again to `5c5846aa1611e4dca5db1a0f87f76a62e57cca0d`. The current targeted fix range is `5c5846aa1611e4dca5db1a0f87f76a62e57cca0d..HEAD` and contains the scanner/test-hardening commits plus the sibling-arm completion commit.
- The bounded affected-test gate was attempted through the canonical token-aware wrapper after the post-cap push. Because the branch legitimately edits runner edge declarations, selection degrades to `AFFECTED_FALLBACK reason=runner-changed` (`selected=all of=all`); the runner then refused to start a full gate while a sibling `feat-one-shot-14288-dockerhub-pulls` affected run was active, yielding `AFFECTED_GATE_REFUSED reason=runner-refused` (rc 4). That is explicitly not a pass. Focused branch suites and the pre-push ratchet lane are the local evidence until the sibling contention clears; the ready-for-review CI battery remains the authoritative full gate. The remote `test` check on the prior draft head was red only because draft-light mode prints `draft: full battery owed at ready`; evaluate the current head rather than treating that expected draft red as a branch assertion failure.

## Operator Constraints


## Post-Planning Collision Re-probe

- Issue #14247 remains OPEN with no closing PR; linked and body-text PR probes returned no collision candidates.
- Anchor probe over the 24 planned files found shared-file overlap with open PRs #6778, #7390, #9051, #9640, and #13557. `pr-overlap-preflight.sh --mode start --files <planned files>` exited 13: overlap is by filename only at this stage, carry on and do not touch those branches; the edit check runs again before merge.
- Duplicate open-issue probe found #14247 plus non-duplicate contextual issues #10582 and #9178. Sentry-named worktree probe found only this branch plus the already-merged `feat-sentry-cost-consolidation` worktree; capacity probe reported `CAPACITY_OK measured_runs=0`.
