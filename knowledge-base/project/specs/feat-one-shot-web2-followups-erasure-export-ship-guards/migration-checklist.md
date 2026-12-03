# Migration checklist: 195, 196, 197 (PR #13387)

## dev apply — done

Applied on shared dev with their verify files (`apps/web-platform/supabase/verify/195_*.sql`, `196_*.sql`, `197_*.sql`). The forward `.sql` files are frozen (blob ids pinned in their tests).

## prd apply — pending

Applied by `web-platform-release.yml` on the merge push: its `migrate` job runs before `verify-migrations` and `deploy` (CTO ruling S2: no migration-first PR; the reconciler tolerates an absent table). The merge is the operator's authorization, stated on the PR body's first line. Post-merge evidence: the release run's `migrate` and `verify-migrations` jobs green on the merge sha, then the postmerge checks AC-P1 to AC-P6 in the plan.

## Rollback

Down migrations 197, 196, 195 in that order, per `knowledge-base/engineering/operations/runbooks/workspace-tree-erasure-reconciler.md` §Rollback (an operator-authorized production write).
