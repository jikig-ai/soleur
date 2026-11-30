# Tasks: legacy Cloudflare charge reminder (Ref #13198)

Plan: `knowledge-base/project/plans/2026-11-30-chore-legacy-cloudflare-charge-reminder-plan.md`

- [x] 1.1 Write `legacy-cf-final-charge-13198.test.sh`; see it fail
- [x] 1.2 Write `legacy-cf-final-charge-13198.sh` (exit 5; 78 under xtrace); both files mode 755
- [x] 1.3 Register: `run_suite` line; regenerate the two TSVs with `--incremental --write`
- [x] 2.1 Write the learning; add the one-line pointer to the 2026-11-29 learning
- [x] 2.2 Search, then file one workflow-fix issue for error (a), `Ref #13198`
- [x] 3.1 Correct the ADR-329 sentence; neighbour line byte-identical
- [ ] 4.1 Run the acceptance checks; push; keep PR 13211 a draft (HOLD until #12931 step 6 is green)
- [ ] 5.1 After merge, agent: append the plan's Phase 5 block (stays-open line, `## Verification` block, unfenced directive) to #13198's body, add the label, dry-run the sweeper
