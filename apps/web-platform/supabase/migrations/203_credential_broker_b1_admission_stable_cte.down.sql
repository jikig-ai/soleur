-- =====================================================================
-- Down migration for 203_credential_broker_b1_admission_stable_cte.sql (#11637, PR #13948).
--
-- Restores the migration-202 definitions of public.credential_broker_repos_valid
-- and public.check_credential_broker_b1_admission while preserving identical
-- service_role-only EXECUTE grants and search_path pinning.
-- =====================================================================

BEGIN;

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.credential_broker_repos_valid(p_repos text[])
  RETURNS boolean
  LANGUAGE plpgsql
  IMMUTABLE
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_len integer;
  v_distinct integer;
  v_item text;
  v_repo text;
BEGIN
  IF p_repos IS NULL THEN
    RETURN false;
  END IF;
  v_len := cardinality(p_repos);
  IF v_len < 1 OR v_len > 64 THEN
    RETURN false;
  END IF;
  FOREACH v_item IN ARRAY p_repos LOOP
    IF v_item IS NULL OR v_item <> lower(v_item) THEN
      RETURN false;
    END IF;
    IF v_item !~ '^[a-z0-9]([a-z0-9-]{0,38})/[a-z0-9._-]{1,100}$' THEN
      RETURN false;
    END IF;
    v_repo := split_part(v_item, '/', 2);
    IF v_repo IN ('.', '..') OR right(v_repo, 4) = '.git' THEN
      RETURN false;
    END IF;
  END LOOP;
  SELECT count(DISTINCT e) INTO v_distinct FROM unnest(p_repos) AS e;
  IF v_distinct <> v_len THEN
    RETURN false;
  END IF;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.check_credential_broker_b1_admission(
  p_workspace_id uuid,
  p_requester_user_id uuid,
  p_repositories text[],
  p_expected_notice_version text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_allowed_repos text[];
  v_member_count bigint;
  v_requester_is_member boolean;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;

  IF p_workspace_id IS NULL THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  SELECT w.allowed_repositories
    INTO v_allowed_repos
    FROM public.credential_broker_b1_workspaces w
   WHERE w.workspace_id = p_workspace_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  SELECT count(*),
         coalesce(bool_or(wm.user_id = p_requester_user_id), false)
    INTO v_member_count, v_requester_is_member
    FROM public.workspace_members wm
   WHERE wm.workspace_id = p_workspace_id;

  IF v_member_count < 1 OR p_requester_user_id IS NULL OR NOT v_requester_is_member THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'no-members');
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.workspace_members wm
     WHERE wm.workspace_id = p_workspace_id
       AND NOT EXISTS (
         SELECT 1
           FROM public.credential_broker_b1_personnel p
          WHERE p.user_id = wm.user_id
       )
  ) THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'non-personnel-member');
  END IF;

  IF p_expected_notice_version IS NULL OR EXISTS (
    SELECT 1
      FROM public.workspace_members wm
     WHERE wm.workspace_id = p_workspace_id
       AND NOT EXISTS (
         SELECT 1
           FROM public.credential_broker_b11_notices n
          WHERE n.user_id = wm.user_id
            AND n.workspace_id = p_workspace_id
            AND n.notice_version = p_expected_notice_version
            AND n.member_left_at IS NULL
       )
  ) THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'notice-missing');
  END IF;

  IF coalesce(cardinality(p_repositories), 0) > 0 THEN
    IF EXISTS (SELECT 1 FROM unnest(p_repositories) AS r WHERE r IS NULL)
       OR NOT (p_repositories <@ v_allowed_repos) THEN
      RETURN jsonb_build_object('admit', false, 'condition', 'repo-not-allowlisted');
    END IF;
  END IF;

  RETURN jsonb_build_object('admit', true);
END;
$$;

REVOKE ALL ON FUNCTION public.check_credential_broker_b1_admission(uuid, uuid, text[], text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_credential_broker_b1_admission(uuid, uuid, text[], text)
  TO service_role;

COMMIT;
