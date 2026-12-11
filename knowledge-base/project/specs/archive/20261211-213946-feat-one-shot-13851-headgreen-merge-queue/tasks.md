# Tasks — `feat-one-shot-13851-headgreen-merge-queue`

- [x] Run live collision checks (PRs, worktrees, leases, capacity, candidate issues); skip `#13881` (PR `#13763` overlap), claim `#13851` via draft PR `#14017`
- [x] Verify GitHub Merge Queue official docs (`HEADGREEN` vs `ALLGREEN`, `max_entries_to_build`, `max_entries_to_merge`) and audit per-PR `merge_group` evaluators (`merge-queue-cla-verify.sh`, `ci-oracle-review.sh`, `ci-parked-hold.sh`, `ci-kb-archive-gate.sh`, Guard-2 `T-mq-1`)
- [x] Obtain formal `soleur:legal:clo` legal assessment and binding `soleur:engineering:cto` technical rulings (Items 1-3)
- [x] Phase 1 (RED): Add `T-mq-1.m16` (`ALLGREEN -> HEADGREEN` parity mutation) to `tests/scripts/test-audit-ruleset-bypass.sh` and confirm RED before guard edit
- [x] Phase 2 (GREEN): Add `grouping_strategy == "ALLGREEN"` safety pin to `_mq_guard2` in `tests/scripts/test-audit-ruleset-bypass.sh` and confirm GREEN
- [x] Phase 3: Update `infra/github/ruleset-ci-required.tf` (comment only), `infra/github/README.md`, `ADR-270`, and `ADR-032`; verify `mq-lever-e-verdict-12269.sh` pickaxe invariance
- [x] Run targeted affected suites + markdownlint + `technical-ruling-gate.sh --branch`
- [x] Run multi-agent code review (`soleur:review`), resolve all findings, run fix-round if needed
- [x] Run QA verification (`soleur:qa`), capture learnings (`soleur:compound`), archive KB artifacts, and ship (`soleur:ship` + `soleur:postmerge`)
