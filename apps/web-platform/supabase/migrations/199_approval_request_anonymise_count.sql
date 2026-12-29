-- 199_approval_request_anonymise_count.sql
-- #11534 (migration-180 P3s), task 8.1 of #11637. Plan:
-- knowledge-base/project/plans/2026-12-09-chore-credential-broker-approval-housekeeping-plan.md, Phase 1, Guard 2.
-- Rulings: knowledge-base/project/specs/feat-one-shot-credential-broker-housekeeping-11637/decision-challenges.md (H3, H10).
--
-- What changes: anonymise_approval_request returns the number of DISTINCT approval_request rows it anonymised or
-- deleted. 180 returned affected + deleted, so a personal-workspace row that the scrub UPDATE anonymised and the
-- memberless DELETE then removed was counted twice. The erasure itself is unchanged: expire the user's live requests,
-- scrub the user's columns, and delete a memberless personal workspace's rows and approval inbox rows. Signature and
-- RETURNS integer are unchanged, so the running application keeps calling it; its only caller
-- (server/account-delete.ts, saga step 5.16) reads only the error. The body is 180's plus exactly the edits listed in
-- test/supabase-migrations/199-body-edits.ts.
--
-- Not changed here: approval_request_inbox_settle (an expired request's inbox item still becomes an info item whether
-- or not it was approved, as the published Privacy Policy says; CLO ruling H9 moves any change to the Gate C-5 PR).
--
-- Numbering: 199 re-probed free on origin/main, every origin/* ref and every worktree on 2026-12-09.
--
-- Locking: CREATE OR REPLACE FUNCTION takes no table lock; the 5 s lock_timeout matches 189 and 198.
--
-- Rollback: see apps/web-platform/docs/migration-rollback.md, section "Approval-request migrations (180, 189, 198, 199)".
-- 199_approval_request_anonymise_count.down.sql restores 180's body.
--
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + the _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

DO $$ BEGIN
  IF to_regclass('public.approval_request') IS NULL
     OR to_regprocedure('public.anonymise_approval_request(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Precondition failed: migration 180 (approval_request and anonymise_approval_request) must be applied before 199';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.anonymise_approval_request(p_user_id uuid)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  affected integer;
  deleted  integer := 0;
  v_overlap integer;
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
  -- The scrub's own RETURNING says which scrubbed rows sit in the personal workspace (v_overlap): the DELETE below
  -- removes those rows too, and a later SELECT could not find them, their user columns being NULL by then.
  WITH scrubbed AS (
    UPDATE public.approval_request
       SET requested_by_user_id = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE requested_by_user_id END,
           decided_by           = CASE WHEN decided_by = p_user_id THEN NULL ELSE decided_by END,
           revoked_by           = CASE WHEN revoked_by = p_user_id THEN NULL ELSE revoked_by END,
           canonical_action     = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE canonical_action END
     WHERE requested_by_user_id = p_user_id
        OR decided_by = p_user_id
        OR revoked_by = p_user_id
    RETURNING workspace_id
  )
  SELECT count(*), count(*) FILTER (WHERE workspace_id = p_user_id)
    INTO affected, v_overlap
    FROM scrubbed;
  PERFORM set_config('app.approval_scrub', 'off', true);

  IF NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = p_user_id) THEN
    PERFORM set_config('app.approval_erase', 'on', true);
    DELETE FROM public.approval_request WHERE workspace_id = p_user_id;
    GET DIAGNOSTICS deleted = ROW_COUNT;
    PERFORM set_config('app.approval_erase', 'off', true);
    DELETE FROM public.inbox_item WHERE workspace_id = p_user_id AND source = 'approval_required';
    -- Distinct rows: the v_overlap rows were counted by the scrub and deleted here (mig 199, #11534).
    RETURN affected - v_overlap + deleted;
  END IF;

  RETURN affected;
END;
$$;

REVOKE ALL ON FUNCTION public.anonymise_approval_request(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.anonymise_approval_request(uuid)
  TO service_role;
