-- verify/199_approval_request_anonymise_count.sql
-- Runtime catalog sentinel for migration 199 (#11534): the live anonymise_approval_request is the fixed one. The shape
-- test (test/supabase-migrations/199-approval-request-anonymise-count.test.ts) asserts the SQL TEXT; this asserts the
-- LIVE catalog after apply. Each row returns bad=1 on a drift; run-verify.sh fails the deploy if any bad=1. Definer,
-- search_path and grants stay with verify/180 (CREATE OR REPLACE keeps the oid). The function is resolved with
-- to_regprocedure, so a missing function reads bad=1, never an ERROR. The fix is pinned by ONE ordered LIKE over the
-- body (the overlap counted from the scrub, subtracted only inside the memberless branch, the plain return after it):
-- prosrc keeps comments, and a comment naming a single fragment no longer satisfies the row. The `_` in a fragment is
-- LIKE's any-one-character wildcard, harmless here. A rollback PR that runs the 199 down deletes this file
-- (apps/web-platform/docs/migration-rollback.md, section "Approval-request migrations (180, 189, 198, 199)").

SELECT 'anonymise_approval_request_exists' AS check_name,
       CASE WHEN to_regprocedure('public.anonymise_approval_request(uuid)') IS NOT NULL THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'anonymise_approval_request_counts_distinct_rows',
       CASE WHEN (SELECT prosrc LIKE '%count(*) FILTER (WHERE workspace_id = p_user_id)%INTO affected, v_overlap%IF NOT EXISTS%RETURN affected - v_overlap + deleted;%END IF;%RETURN affected;%'
                         AND prosrc NOT LIKE '%affected + deleted%'
                    FROM pg_proc WHERE oid = to_regprocedure('public.anonymise_approval_request(uuid)')) THEN 0 ELSE 1 END::int;
