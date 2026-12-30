# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14942-adapt-broker-graphql-skills/knowledge-base/project/plans/2026-12-29-chore-adapt-broker-graphql-skills-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14942-adapt-broker-graphql-skills-20261229T230143Z

### Errors
None

### Decisions
- CTO Ruling T1 (Option A, 2026-12-29): Keep closingIssuesReferences and closedByPullRequestsReferences refused in graphql-fields.ts; adapt all 7 skill/reference files to split state/core fields from linked fields and explicitly disclose refusal as unverified.
- CTO Ruling T2 (Option A, 2026-12-29): Remove closingIssuesReferences from queryExternalPr in feature-orchestrator.mjs, query it via separate queryExternalPrClosingIssues gated on merged && normalizeIssueNumber(node.issue), validate object/int/same-repo URL, fail closed with pr-closing-issues-unverified + transportOk: false.
- CPO Assessment (2026-12-29): Brand-survival threshold aggregate pattern; Product/UX Gate tier NONE; plain-language honest-reporting contracts matching vend-agent-text.ts.
- Byte-Ceiling & Guard Design: >=77 B headroom on all four lifecycle SKILL.md files (zero diff to skill-body-budget.json), Guard 1 in components.test.ts, T77 in feature-orchestrator-graph.test.sh.
- Pre-existing bug folded in: gh pr view <N> --json state,merged -> state,mergedAt on plan/SKILL.md:130.

### Components Invoked
- soleur:plan
- soleur:deepen-plan
- soleur:engineering:cto (Rule interface - Items T1 & T2)
- soleur:product:cpo
- soleur:product:spec-flow-analyzer
- soleur:engineering:research:repo-research-analyst
- soleur:engineering:research:learnings-researcher
- soleur:engineering:discovery:functional-discovery

## Operator Constraints

- constraint: CI is the gate, full suites and type checks run in CI, locally only the small tests for changed lines.
- constraint: The credential broker flag stays 0 in dev and prd.
- ci-is-the-gate: CI is the gate, full suites and type checks run in CI, locally only the small tests for changed lines.
