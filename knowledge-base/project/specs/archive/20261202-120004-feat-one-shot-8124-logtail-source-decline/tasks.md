---
branch: feat-one-shot-8124-logtail-source-decline
plan: knowledge-base/project/plans/2026-12-02-docs-decline-logtail-source-amend-adr-198-plan.md
issue: 8124
lane: single-domain
---

# Tasks — decline logtail_source for Logs ingest tokens; amend ADR-198 (#8124)

Exact replacement texts and acceptance commands are in the plan. Copy them from its fenced blocks.

## 1. Setup

- 1.1 Re-run the duplicate search: `gh issue list --state open --search "logtail_source Sensitive"`.
  Expect only #8124.
- 1.2 Create the deferral issue (plan Phase 1). Use the body from the plan, the labels
  `type/chore,domain/engineering,observability,priority/p3-low` and the milestone
  `Post-MVP / Later`. Record its number as DEFER_N.

## 2. Core Implementation

- 2.1 ADR-198: replace the italic "Premise stale" note (plan Phase 2, step 1).
- 2.2 ADR-198: append the 2026-12-02 (#8124) addendum after the final "See also ADR-283" line, and
  substitute DEFER_N in both places (plan Phase 2, step 2).
- 2.3 ADR-218: append the `[Status 2026-12-02 (PR 13338): ...]` annotation to the
  `logtail_source` Consequences bullet (plan Phase 3).
- 2.4 inngest.tf: replace the four stale IaC-gap comment lines (plan Phase 4).
- 2.5 variables.tf: replace the description substring of `git_data_betterstack_logs_token` (plan
  Phase 5).

## 3. Testing

- 3.1 Run the plan's Phase 6 block: terraform fmt and validate in a subshell, the
  betterstack-alert-structure test, markdown-lint, the human-steps lint and c4-count-parity.
- 3.2 Check AC1–AC11.
- 3.3 PR body: `Closes #8124`, `Ref #12867`, `Ref #13157`. The first line answers "mutates
  production?" with No.
- 3.4 After merge: read the apply-web-platform-infra run for the merge commit (AC12) and confirm
  that #8124 closed (AC13).
