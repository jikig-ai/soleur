-- verify/216_credential_broker_b1_admission_list_first.sql
-- Runtime catalog sentinel for migration 216 (#13946, #11637): the live check_credential_broker_b1_admission answers for a
-- workspace that is not on the list before it reads a member, personnel or notice row. Each row returns bad=1 on a drift.
--   1. STABLE gives the list check and the statement after it one snapshot.
--   2. The live body, from its FIRST character through the start of 203's statement, so no other read fits before the check.
--   3. The whole live body is 216's: md5(prosrc). A later migration that changes the function changes this row too, and with it
--      test/supabase-migrations/216-credential-broker-b1-admission-list-first.test.ts and the live case that runs 216's down.
--   4. The owner bypasses row security (the tables have it on without a policy, so another owner could see an empty list, and a
--      listed workspace would read as not listed), and nobody but the owner and service_role may execute it.
-- The function is resolved with to_regprocedure, so a missing function reads bad=1, never an ERROR. Definer rights and
-- search_path stay with verify/203. Run this file against production right before the broker flip script: the release skips
-- its verify-migrations job (#9471). The pull request of a forward migration that reverses 216 deletes this file
-- (apps/web-platform/docs/migration-rollback.md, section "Credential-broker list check (216)").

SELECT 'b1_admission_is_stable' AS check_name,
       CASE WHEN (SELECT provolatile = 's' FROM pg_proc
                   WHERE oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid, uuid, text[], text)')) THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'b1_admission_checks_the_list_before_any_member_read',
       CASE WHEN (SELECT starts_with(prosrc, $frag$
DECLARE
  v_allowed_repos text[];
  v_ws_listed boolean := false;
  v_member_count bigint := 0;
  v_requester_is_member boolean := false;
  v_all_personnel boolean := false;
  v_all_noticed boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_workspace_id IS NULL THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  -- Step 0 (216): a workspace that is not on the list is answered from the list alone, before any member, personnel or
  -- notice row is read. STABLE makes this read and the statement below use one snapshot (that of the calling query), so
  -- the function must stay STABLE. The statement below checks the list again on purpose: if the function ever stops being
  -- STABLE, a workspace taken off the list between the two reads still gets this answer and cannot reach step 5 without a
  -- repository list. Do not remove it as dead code.
  IF NOT EXISTS (
    SELECT 1
      FROM public.credential_broker_b1_workspaces w
     WHERE w.workspace_id = p_workspace_id
  ) THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  -- Steps 1-4 in one single-statement MVCC snapshot so concurrent membership, allowlist, or notice mutations
  -- cannot split admission evaluation across separate snapshots.
  WITH ws AS ($frag$)
                    FROM pg_proc
                   WHERE oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid, uuid, text[], text)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_admission_body_is_216',
       CASE WHEN (SELECT md5(prosrc) = '480be6c022c49972374d1467bd456623' FROM pg_proc
                   WHERE oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid, uuid, text[], text)')) THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'b1_admission_owner_bypasses_rls_and_only_service_role_may_execute',
       CASE WHEN EXISTS (SELECT 1 FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner
                          WHERE p.oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid, uuid, text[], text)')
                            AND (r.rolbypassrls OR r.rolsuper)
                            AND p.proacl IS NOT NULL
                            AND NOT EXISTS (SELECT 1 FROM aclexplode(p.proacl) a
                                             WHERE a.grantee NOT IN (p.proowner, 'service_role'::regrole))) THEN 0 ELSE 1 END::int;
