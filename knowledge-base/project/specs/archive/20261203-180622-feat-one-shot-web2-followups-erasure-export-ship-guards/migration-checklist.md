# Migration checklist: 195, 196, 197 (PR #13387)

## dev apply — done

Applied on shared dev with their verify files (`apps/web-platform/supabase/verify/195_*.sql`, `196_*.sql`, `197_*.sql`). The forward `.sql` files are frozen (blob ids pinned in their tests). Evidence: 195 by this PR's tenant-integration run (`review-fix-plan.md`); 196 at 6497744e57, blob a643a659 (`review-fix-round-4.md` R4-1); 197 by CI run 47097347601 at 1d7414dd8e, blob 86d0e9b5 (`review-fix-round-5.md` R5-0).

## prd apply — pending

Applied by `web-platform-release.yml` on its `workflow_run` arm: the run started when the `CI` workflow completes on `main` for the merge sha. The push-triggered run of the same workflow only builds the release; its `migrate` and `verify-migrations` jobs show as skipped. In the `workflow_run` run, `resolve-target`, then `migrate`, then `verify-migrations` run before `deploy` (CTO ruling S2: no migration-first PR; the reconciler tolerates an absent table). If CI on the merge sha is red, nothing is applied. The merge is the operator's authorization, stated on the PR body's first line. Post-merge evidence: in the `workflow_run`-event run whose `resolve-target` head sha equals the merge sha, `migrate` and `verify-migrations` are green; then the postmerge checks AC-P1 to AC-P6 in `knowledge-base/project/plans/archive/20261203-180622-2026-12-02-fix-web2-followups-erasure-export-ship-guards-plan.md`. Find the run with `gh run list --workflow web-platform-release.yml --event workflow_run --commit <merge-sha>`.

## Rollback

Default: leave the schema in place and revert the code (`knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` §Rollback steps 1-2). Run the down files only if the schema must go, and only after the revert is deployed: 197, then 196, then 195. Each refuses while the next is still applied or while blocking rows exist. Running a down file while the new code serves makes every account deletion fail. The release pipeline never applies `.down.sql`. Running them is an operator-authorized production write per the runbook's §Rollback.
