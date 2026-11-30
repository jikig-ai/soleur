---
lane: single-domain
plan: knowledge-base/project/plans/2026-11-30-chore-bastion-dispatch-rehearsal-tie-plan.md
---

# Tasks — #12942 bastion dispatch rehearsal tie

## Phase 0: Preconditions

- [x] 0.1 Fetch and rebase on origin/main (onto 13168 / 13154 if merged)
- [x] 0.2 Read the newest #12931 comments; record whether step 6 is green: NOT green at 2026-11-30T12:40Z

## Phase 1: Tests first (RED), tests/scripts/test-bastion-host-replace-workflow.sh

- [x] 1.1 S9 rows (replace): job list, JOB_KEYS, needs, STEP_ENV, S8 scope, row rename
- [x] 1.2 S10 rows (create): TOP_KEYS, WF_ENV, job list, JOB_KEYS, needs, step-shape, plan line
- [x] 1.3 Parsed rehearsal job equals the parsed canonical job, both callees
- [x] 1.4 Guard 3 executed rows, both callees; BASE_CTX; V rows on plan_only=true; LP; never-echoed real row and mutant
- [x] 1.5 Anchor X22, job-level env, checkout-ref mutators; X23 adds a third job; Guard 2 mutations

## Phase 2: Workflows (GREEN)

- [x] 2.1 Validate steps (confirm contract, run attempt)
- [x] 2.2 needs (right after runs-on) and the rehearsal job, after the apply job
- [x] 2.3 plan_only summaries
- [x] 2.4 confirm descriptions, headers, infra-validation.yml comment

## Phase 3: Registration gate

- [x] 3.1 DED_CALLEES, slice_job file argument, stem counts, slice identity
- [x] 3.2 Mutation rows, helpers, needles, H-green on three files
- [x] 3.3 Re-measure MIN_ASSERTS, MIN_CHECKS, MIN_MUT

## Phase 4: Docs

- [x] 4.1 bastion-host.md
- [x] 4.2 ADR-327 addendum 2026-11-30

## Phase 5: Verify and ship

- [x] 5.1 AC5 targeted tests, one at a time
- [x] 5.2 AC6 linters
- [x] 5.3 AC4 freeze gate prints only `scripts/lib/test-relevance-paths.sh`; merge held until #12931 step 6 is recorded green (ruling K)
- [x] 5.4 Rebase, push, re-read #12931 right before arming; no skip token while no push path is touched
- [ ] 5.5 One line on #12931 naming the PR and files
