-- verify/214_approval_request_vend_used_before.sql
-- Runtime catalog sentinel for migration 214 (#13618, #11637): the live create_vend_approval_request answers `used_before`.
-- The shape test (test/supabase-migrations/214-approval-request-vend-used-before.test.ts) asserts the SQL TEXT; this asserts
-- the LIVE catalog after apply. The row returns bad=1 on a drift; run-verify.sh fails the deploy if any bad=1. Definer,
-- search_path, grants, the vend name and the second deny check stay with verify/198 (CREATE OR REPLACE keeps the oid). The
-- function is resolved with to_regprocedure, so a missing function reads bad=1, never an ERROR. The change is pinned as ONE
-- unbroken piece of the live body, from the assignment of v_used through the RETURN with the key: any other condition, order
-- or assignment inside it reads bad=1. A rollback PR that runs the 214 down deletes this file
-- (apps/web-platform/docs/migration-rollback.md, section "Approval-request migrations (180, 189, 198, 199)").

SELECT 'create_vend_approval_request_answers_used_before' AS check_name,
       CASE WHEN (SELECT position($frag$
  v_used := EXISTS (
    SELECT 1 FROM public.approval_request
     WHERE conversation_id = p_conversation_id
       AND action_sha256 = p_action_sha256
       AND tool_name = 'mcp__soleur_platform__credential_vend'
       AND status = 'consumed'
  );

  RETURN jsonb_build_object('approval', to_jsonb(v_row), 'created', v_created, 'request_count', v_count,
                            'notify', v_notify, 'expires_at', v_row.expires_at, 'previous_status', v_prev,
                            'used_before', v_used);
$frag$ IN prosrc) > 0
                    FROM pg_proc WHERE oid = to_regprocedure('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)')) THEN 0 ELSE 1 END::int AS bad;
