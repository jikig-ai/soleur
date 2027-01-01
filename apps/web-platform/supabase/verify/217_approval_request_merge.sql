-- verify/217_approval_request_merge.sql
-- Runtime catalog sentinel for migration 217 (#14893): a merge request can be stored, and it is approved only with the hash of
-- the action the Owner was shown. The migration-shape test (test/supabase-migrations/217-approval-request-merge.test.ts)
-- asserts the SQL TEXT; this asserts the LIVE catalog after apply. Each row returns bad=1 on a drift; run-verify.sh fails the
-- deploy if any bad=1. A rollback PR deletes this file (217 down header).
--
-- Each row reads the merge name in one of the four places that must agree. That the CHECKs are validated, that the shown-hash
-- CHECK keeps its IS NOT NULL conjunct and that decide_approval raises AP409 stay in verify/189 and verify/198.

SELECT 'approval_request_tool_name_check_admits_merge' AS check_name,
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint
                          WHERE conrelid = 'public.approval_request'::regclass
                            AND contype = 'c'
                            AND conname = 'approval_request_tool_name_check'
                            AND convalidated
                            AND strpos(pg_get_constraintdef(oid), '''mcp__soleur_platform__github_merge_pull_request''') > 0)
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'approval_request_shown_hash_check_covers_vend_and_merge',
       CASE WHEN EXISTS (SELECT 1 FROM pg_constraint
                          WHERE conrelid = 'public.approval_request'::regclass
                            AND contype = 'c'
                            AND conname = 'approval_request_vend_shown_hash_check'
                            AND convalidated
                            AND strpos(pg_get_constraintdef(oid), '''mcp__soleur_platform__credential_vend''') > 0
                            AND strpos(pg_get_constraintdef(oid), '''mcp__soleur_platform__github_merge_pull_request''') > 0)
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'approval_request_guard_allows_shown_hash_on_merge',
       CASE WHEN (SELECT prosrc LIKE '%OR NEW.tool_name NOT IN (''mcp__soleur_platform__credential_vend'', ''mcp__soleur_platform__github_merge_pull_request'')) THEN%' FROM pg_proc WHERE oid = to_regprocedure('public.approval_request_guard()')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'decide_approval_refuses_unshown_merge_approve',
       CASE WHEN (SELECT prosrc LIKE '%IF p_decision = ''approve'' AND v_row.tool_name = ANY (ARRAY[''mcp__soleur_platform__credential_vend'', ''mcp__soleur_platform__github_merge_pull_request''])%AP409%' FROM pg_proc WHERE oid = to_regprocedure('public.decide_approval(uuid, text, text)')) THEN 0 ELSE 1 END::int;
