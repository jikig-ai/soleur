-- =====================================================================
-- Migration 203: Credential Broker PR-3c — STABLE single-CTE MVCC snapshot
-- for check_credential_broker_b1_admission and 1D array guard for
-- credential_broker_repos_valid (#11637, PR #13948, #8583).
--
-- Applied after immutable dev-ledgered 202_credential_broker_b1_b11_stores.sql:
--   1. Adds array_ndims(p_repos) IS DISTINCT FROM 1 guard to
--      public.credential_broker_repos_valid(text[]) rejecting 2D+ arrays.
--   2. Marks public.check_credential_broker_b1_admission(...) STABLE and
--      evaluates Steps 1-4 in one single-statement CTE query so concurrent
--      membership/allowlist/notice mutations cannot split across MVCC
--      snapshots under READ COMMITTED.
--
-- Zero seed rows; zero table/grant/RLS changes.
-- =====================================================================

SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('public.credential_broker_b1_workspaces') IS NULL
     OR to_regclass('public.credential_broker_b1_personnel') IS NULL
     OR to_regclass('public.credential_broker_b11_notices') IS NULL
     OR to_regclass('public.workspace_members') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 203 precondition failed: migration 202 tables and public.workspace_members must exist before 203',
      DETAIL  = 'Schema-vs-ledger drift class (issue 4338).',
      HINT    = 'Verify migration 202_credential_broker_b1_b11_stores.sql is applied before 203.';
  END IF;
END $$;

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
  IF array_ndims(p_repos) IS DISTINCT FROM 1 THEN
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
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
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

  -- Steps 1-4 in one single-statement MVCC snapshot so concurrent membership, allowlist, or notice mutations
  -- cannot split admission evaluation across separate snapshots.
  WITH ws AS (
    SELECT w.allowed_repositories
      FROM public.credential_broker_b1_workspaces w
     WHERE w.workspace_id = p_workspace_id
  ),
  members AS (
    SELECT wm.user_id,
           EXISTS (
             SELECT 1
               FROM public.credential_broker_b1_personnel p
              WHERE p.user_id = wm.user_id
           ) AS is_personnel,
           (
             p_expected_notice_version IS NOT NULL
             AND EXISTS (
               SELECT 1
                 FROM public.credential_broker_b11_notices n
                WHERE n.user_id = wm.user_id
                  AND n.workspace_id = p_workspace_id
                  AND n.notice_version = p_expected_notice_version
                  AND n.member_left_at IS NULL
             )
           ) AS has_notice
      FROM public.workspace_members wm
     WHERE wm.workspace_id = p_workspace_id
  )
  SELECT (SELECT ws.allowed_repositories FROM ws),
         EXISTS (SELECT 1 FROM ws),
         count(*),
         coalesce(bool_or(m.user_id = p_requester_user_id), false),
         coalesce(bool_and(m.is_personnel), false),
         coalesce(bool_and(m.has_notice), false)
    INTO v_allowed_repos,
         v_ws_listed,
         v_member_count,
         v_requester_is_member,
         v_all_personnel,
         v_all_noticed
    FROM members m;

  -- Step 1: Workspace must be on the B-1 allowlist.
  IF NOT v_ws_listed THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');
  END IF;

  -- Step 2: Workspace must have >= 1 member AND p_requester_user_id must be a current member (prevents 0-member vacuous truth).
  IF v_member_count < 1 OR p_requester_user_id IS NULL OR NOT v_requester_is_member THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'no-members');
  END IF;

  -- Step 3: Every current member must exist in credential_broker_b1_personnel.
  IF NOT v_all_personnel THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'non-personnel-member');
  END IF;

  -- Step 4: Every current member must hold a current-version active B-11 notice record for this workspace.
  IF p_expected_notice_version IS NULL OR NOT v_all_noticed THEN
    RETURN jsonb_build_object('admit', false, 'condition', 'notice-missing');
  END IF;

  -- Step 5: When session repositories are supplied, require zero NULL elements and subset of allowed_repositories.
  IF coalesce(cardinality(p_repositories), 0) > 0 THEN
    IF EXISTS (SELECT 1 FROM unnest(p_repositories) AS r WHERE r IS NULL)
       OR NOT (p_repositories <@ v_allowed_repos) THEN
      RETURN jsonb_build_object('admit', false, 'condition', 'repo-not-allowlisted');
    END IF;
  END IF;

  -- Step 6: Admitted (closed response; never echoes user ids, member counts, or repo names).
  RETURN jsonb_build_object('admit', true);
END;
$$;

REVOKE ALL ON FUNCTION public.check_credential_broker_b1_admission(uuid, uuid, text[], text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_credential_broker_b1_admission(uuid, uuid, text[], text)
  TO service_role;
