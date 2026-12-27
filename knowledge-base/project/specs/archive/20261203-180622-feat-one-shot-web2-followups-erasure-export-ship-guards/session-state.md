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
- Initial fan-out (historical): 5 write-only agents (P1-2 hooks/ledgers, P3 erasure, P4 export, P5 serve gate, P6-7 legal/ADR); lead commits. Review fix rounds 1-7 followed (review-fix-*.md).
- Migrations 195, 196 and 197 are applied on shared dev; their forward .sql files are frozen (blob ids pinned in their tests, R5-0, R6-12) and their down and verify files stay editable; 198 is the next free number.
- Session restart interrupted all 5 agents; partial output checkpointed in WIP f8748070d3, agents resumed.
- P6-7 committed 7c520665c4. Review-gate items for CLO: transcript exposure start <T0> = 2026-03-18 (no prod `docker run` ever bound $HOME), wider than Finding A's 2026-11-05; legal text dated 2026-12-02 — re-date L1/L3/L7 + Last Updated and re-pin SHAs if merge slips.
- #13366 count read (prod, counts only): dsar_export_jobs = 0 rows ever → #13390 re-offer population is 0.
- Cross-scope forwards: TOM4 SHAPE_IV/NOT_CUSTOMER_DATA + DPA template → P3; runbook L6/#13389/(c) widening → P5.

## Ship checklist additions (fix round 2, 2026-12-03)
- L9 (CLO): set every "Since December 2, 2026" behaviour-start phrase (PP 4.16; GDPR 3.18, 8.4, Section 9, item 14; DPD 10.3(k)) and each byline's "Last Updated" date (canonical + mirror hero) to the merge date (UTC); re-pin legal-doc-shas.ts; rerun legal lints + legal-doc-shas guard/consistency tests. Must land before the merge commit, so pick the date the merge will happen.
- Create the Flagsmith pause flag before merge (operator, typed yes): runbook workspace-tree-erasure-reconciler.md §Emergency stop.
