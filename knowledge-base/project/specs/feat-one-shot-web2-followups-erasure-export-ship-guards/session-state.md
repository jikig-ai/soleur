# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-02-fix-web2-followups-erasure-export-ship-guards-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-web2-followups-erasure-export-ship-guards-20261202T154825Z

### Errors
- First push of the deepen commit rejected by remote; retry succeeded.
- gitleaks pre-commit hook timed out on a combined add+commit; split into separate calls.
- Python replace scripts hit assertion mismatches and were rerun; a duplicated Guard 6 block was removed.

### Decisions
- One PR (#13387): Closes #13373, #13384. Ref #13364, #13366, #13365, #13351, #12986 (docs PRs carry closure).
- #13365 disk move split to its own PR (CTO Q4/S1: ci-deploy.sh merge auto-applies to both prod hosts, must revert independently).
- Cross-host erasure: request row + per-host done rows, per-host reconciler loop behind identity gate + pause flag, report-only orphan sweep.
- DSAR export: store fetch when local copy incomplete; fail with workspace_source_unavailable rather than ship incomplete.
- R5 serve gate: cf-lb-predispatch-audit-check.sh before any web-2 serve dispatch.

### Components Invoked
- soleur:plan, soleur:gdpr-gate, soleur:plan-review, soleur:deepen-plan; agents cto, clo, cpo, dhh/kieran/simplicity/architecture reviewers, spec-flow-analyzer

## Operator Constraints

- constraint: Resolve these open follow-ups in ONE PR if feasible, split only if a reviewer-grade reason forces it, and say why.
- constraint: 12986 is an operator authorization, NOT a work target, do not close it, reference it with Ref, never Closes.
- constraint: Production acts, redeploy and serve dispatch, stay operator holds.

## Work Phase
- Fan-out: 5 write-only agents (P1-2 hooks/ledgers, P3 erasure, P4 export, P5 serve gate, P6-7 legal/ADR); lead commits.
- Migration ordinal 195 (sibling PR #9051 worktree holds 190-194; dev _schema_migrations tops at 189).
