-- 199_approval_request_anonymise_count.down.sql
-- Reverts 199: restores 180's anonymise_approval_request verbatim (it returns affected + deleted again, counting a
-- deleted personal-workspace row twice). No data effect; the erasure is the same either way.
--
-- The migration runner never runs down files; this one is applied by hand as ONE transaction. Order, verify files to
-- delete and the run recipe: apps/web-platform/docs/migration-rollback.md, section
-- "Approval-request migrations (180, 189, 198, 199)". Keep 199_*.sql and its _schema_migrations row.
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 199_approval_request_anonymise_count.down.sql

BEGIN;

SET LOCAL lock_timeout = '5s';

-- 180 body, verbatim.
CREATE OR REPLACE FUNCTION public.anonymise_approval_request(p_user_id uuid)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  affected integer;
  deleted  integer := 0;
  v_stale  record;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'approval: service role only' USING ERRCODE = '42501';
  END IF;
  PERFORM set_config('app.approval_rpc', 'on', true);

  FOR v_stale IN
    UPDATE public.approval_request
       SET status = 'expired', expired_at = now()
     WHERE requested_by_user_id = p_user_id
       AND status IN ('pending', 'approved')
    RETURNING id, workspace_id
  LOOP
    PERFORM public.approval_request_inbox_settle(v_stale.workspace_id, v_stale.id, 'fyi');
  END LOOP;

  PERFORM set_config('app.approval_scrub', 'on', true);
  UPDATE public.approval_request
     SET requested_by_user_id = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE requested_by_user_id END,
         decided_by           = CASE WHEN decided_by = p_user_id THEN NULL ELSE decided_by END,
         revoked_by           = CASE WHEN revoked_by = p_user_id THEN NULL ELSE revoked_by END,
         canonical_action     = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE canonical_action END
   WHERE requested_by_user_id = p_user_id
      OR decided_by = p_user_id
      OR revoked_by = p_user_id;
  GET DIAGNOSTICS affected = ROW_COUNT;
  PERFORM set_config('app.approval_scrub', 'off', true);

  IF NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = p_user_id) THEN
    PERFORM set_config('app.approval_erase', 'on', true);
    DELETE FROM public.approval_request WHERE workspace_id = p_user_id;
    GET DIAGNOSTICS deleted = ROW_COUNT;
    PERFORM set_config('app.approval_erase', 'off', true);
    DELETE FROM public.inbox_item WHERE workspace_id = p_user_id AND source = 'approval_required';
  END IF;

  RETURN affected + deleted;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_approval_request(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.anonymise_approval_request(uuid)
  TO service_role;

COMMIT;
