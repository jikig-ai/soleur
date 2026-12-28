# Tasks: feat-one-shot-9850-s8-legacy-runner-tool-classification

Closes: #9850
Refs: #9842, #9854, #9851

- [x] Phase 0: Create fresh worktree from `origin/main`, open draft PR `#14877`, init tally
- [x] Phase 1: Inventory MCP tool families, transitive closures, resume paths, and obtain CTO binding rulings T1–T4
- [x] Phase 2: Lock pre-run `S8-1`–`S8-6` criteria in `ADR-355` (before executing S8 evaluator)
- [x] Phase 3: Implement quarantined S8 AST inventory, second-bundle gate, resume simulator, evaluator, and boundary guard under `apps/web-platform/test/s8-legacy-runner-classification-spike/` + `real-sdk-files.ts` registration
- [x] Phase 4: Run S8 suite, capture verbatim metrics, write `knowledge-base/project/s8-legacy-runner-tool-classification-and-resume-results.md`, and update `ADR-355` S8 outcome row (`status: proposed` preserved)
- [x] Phase 5: Run all repo-wide guards (`tsc`, `eslint`, sibling guards, `repo-wide-containment`, `bwrap-test-wrapper`, `ready-repo-scanning-guards`, `pre-push-ratchet-lane`)
- [x] Phase 6: Run multi-agent `soleur:review`, fix all P1/P2/P3 findings, capture learning (`soleur:compound`), archive KB artifacts, post `Review-Evidence`
- [ ] Phase 7: Mark PR ready, verify green CI + CodeQL, merge via merge queue, run `deploy-arm.sh` + `soleur:postmerge`, comment verbatim verdict on `#9842`, clean up worktree
