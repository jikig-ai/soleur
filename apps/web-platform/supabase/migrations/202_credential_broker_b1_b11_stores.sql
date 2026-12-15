-- 202_credential_broker_b1_b11_stores.sql
-- #11637 PR-3c: Credential Broker B-1 allowlist stores and B-11 prior-information notice store.
-- Plan: knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3c-plan.md (§1, Guard 3, AC-C1, AC-L10).
-- Rulings: knowledge-base/project/specs/feat-credential-broker-pr3c-11637/decision-challenges.md (T1, S-3c-1, S-3c-2, L-3c-1, L-3c-4).
--
-- GDPR Art. 30 Processing Activity: PA-43 (Credential broker internal-test B-1 allowlist and B-11 notice stores).
-- LAWFUL_BASIS: Art. 6(1)(f) GDPR (legitimate interest) — confine State-B internal-test credential brokering to
--   Jikigai-owned workspaces, Jikigai personnel, and members who have received Code du travail L.1222-4 prior
--   information and GDPR Art. 13 notice.
-- RETENTION:
--   * credential_broker_b1_workspaces: kept while the workspace is listed for internal testing; removed via
--     remove_credential_broker_b1_workspace, on memberless solo-workspace Art. 17 erasure (erase_credential_broker_b1_b11_user,
--     account-delete.ts step 5.17), or via ON DELETE CASCADE from public.workspaces.
--   * credential_broker_b1_personnel: kept while the individual is active Jikigai personnel; deleted on offboarding
--     via remove_credential_broker_b1_personnel and immediately on Art. 17 account deletion (erase_credential_broker_b1_b11_user
--     plus ON DELETE CASCADE from public.users). Exported under Art. 15 DSAR.
--   * credential_broker_b11_notices: kept while the member belongs to a listed B-1 workspace plus 2 years after leaving
--     or workspace de-listing (Code du travail L.1471-1), reconciled daily by pg_cron job
--     credential_broker_b11_retention_purge calling purge_credential_broker_b11_notices(); deleted immediately on Art. 17
--     account deletion (erase_credential_broker_b1_b11_user plus ON DELETE CASCADE from public.users). Exported under Art. 15 DSAR.
--
-- Dark at merge: FLAG_CREDENTIAL_BROKER=0 in dev/prd and ZERO seed rows are inserted by this migration.
-- Access control (Art. 32): RLS enabled (never FORCE), zero policies, REVOKE ALL from PUBLIC, anon, authenticated,
--   and service_role; service_role holds SELECT ONLY on credential_broker_b1_personnel and credential_broker_b11_notices
--   for the Art. 15 DSAR export worker (dsar-export.ts) and ZERO table privileges on credential_broker_b1_workspaces.
--   All mutations and admission checks execute via service_role-only SECURITY DEFINER RPCs.
-- Transaction wrapping: NO top-level BEGIN/COMMIT (run-migrations.sh wraps body + _schema_migrations INSERT).

SET LOCAL lock_timeout = '5s';

-- =====================================================================
-- 0. Preconditions: referenced public tables exist
-- =====================================================================

DO $$
BEGIN
  IF to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.workspace_members') IS NULL THEN
    RAISE EXCEPTION USING
      MESSAGE = 'Migration 202 precondition failed: public.workspaces, public.users, and public.workspace_members must exist before 202',
      DETAIL  = 'Schema-vs-ledger drift class (issue 4338).',
      HINT    = 'Verify prior migrations are applied before applying 202_credential_broker_b1_b11_stores.sql.';
  END IF;
END $$;

-- =====================================================================
-- 1. Pure IMMUTABLE repository allowlist validator (parity with REPOSITORY_RE in session-scope.ts)
-- =====================================================================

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

-- =====================================================================
-- 2. Tables (zero seed rows inserted)
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.credential_broker_b1_workspaces (
  workspace_id uuid PRIMARY KEY REFERENCES public.workspaces(id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test credential broker to Jikigai-owned workspaces and repositories (PA-43)
  allowed_repositories text[] NOT NULL CHECK (cardinality(allowed_repositories) BETWEEN 1 AND 64 AND public.credential_broker_repos_valid(allowed_repositories)), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test credential broker to Jikigai-owned workspaces and repositories (PA-43)
  added_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test credential broker to Jikigai-owned workspaces and repositories (PA-43)
);

CREATE TABLE IF NOT EXISTS public.credential_broker_b1_personnel (
  user_id uuid PRIMARY KEY REFERENCES public.users(id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test feature to Jikigai personnel (PA-43)
  added_at timestamptz NOT NULL DEFAULT now() -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — confine internal-test feature to Jikigai personnel (PA-43)
);

CREATE TABLE IF NOT EXISTS public.credential_broker_b11_notices (
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — evidence of Art. 13 notice and Code du travail L.1222-4 prior information (PA-43)
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE CASCADE, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — evidence of Art. 13 notice and Code du travail L.1222-4 prior information (PA-43)
  notice_version text NOT NULL CHECK (notice_version ~ '^b11-v[0-9]+(\.[0-9]+)?$'), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — evidence of Art. 13 notice and Code du travail L.1222-4 prior information (PA-43)
  recorded_at timestamptz NOT NULL DEFAULT now(), -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — evidence of Art. 13 notice and Code du travail L.1222-4 prior information (PA-43)
  member_left_at timestamptz NULL, -- LAWFUL_BASIS: Art. 6(1)(f) GDPR — evidence of Art. 13 notice and Code du travail L.1222-4 prior information (PA-43)
  PRIMARY KEY (user_id, workspace_id)
);

CREATE INDEX IF NOT EXISTS credential_broker_b11_notices_purge_idx
  ON public.credential_broker_b11_notices (member_left_at)
  WHERE member_left_at IS NOT NULL;

-- =====================================================================
-- 3. Deny-all RLS (never FORCE) & strict table privilege posture
-- =====================================================================

ALTER TABLE public.credential_broker_b1_workspaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.credential_broker_b1_personnel ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.credential_broker_b11_notices ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.credential_broker_b1_workspaces FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.credential_broker_b1_personnel FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.credential_broker_b11_notices FROM PUBLIC, anon, authenticated, service_role;

-- soleur:no-data-api: public.credential_broker_b1_workspaces — service-role RPC-only B-1 workspace allowlist (PA-43); zero api-role table privileges
-- DSAR worker (dsar-export.ts) reads personnel and notice rows via service_role SELECT only; all writes are RPC-only.
GRANT SELECT ON TABLE public.credential_broker_b1_personnel TO service_role;
GRANT SELECT ON TABLE public.credential_broker_b11_notices TO service_role;

-- =====================================================================
-- 4. Membership sync trigger for B-11 retention clock (Code du travail L.1471-1)
-- =====================================================================

CREATE OR REPLACE FUNCTION public.credential_broker_b11_sync_membership()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    UPDATE public.credential_broker_b11_notices
       SET member_left_at = now()
     WHERE user_id = OLD.user_id
       AND workspace_id = OLD.workspace_id
       AND member_left_at IS NULL;
    RETURN OLD;
  ELSIF TG_OP = 'INSERT' THEN
    IF EXISTS (
      SELECT 1
        FROM public.credential_broker_b1_workspaces w
       WHERE w.workspace_id = NEW.workspace_id
    ) THEN
      UPDATE public.credential_broker_b11_notices
         SET member_left_at = NULL
       WHERE user_id = NEW.user_id
         AND workspace_id = NEW.workspace_id
         AND member_left_at IS NOT NULL;
    END IF;
    RETURN NEW;
  END IF;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.credential_broker_b11_sync_membership()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS credential_broker_b11_sync_membership ON public.workspace_members;
CREATE TRIGGER credential_broker_b11_sync_membership
  AFTER INSERT OR DELETE ON public.workspace_members
  FOR EACH ROW
  EXECUTE FUNCTION public.credential_broker_b11_sync_membership();

-- =====================================================================
-- 5. Atomic SECURITY DEFINER RPCs (service_role only)
-- =====================================================================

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

CREATE OR REPLACE FUNCTION public.upsert_credential_broker_b1_workspace(
  p_workspace_id uuid,
  p_allowed_repositories text[]
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'credential_broker: workspace_id required' USING ERRCODE = '22023';
  END IF;
  IF NOT public.credential_broker_repos_valid(p_allowed_repositories) THEN
    RAISE EXCEPTION 'credential_broker: invalid allowed_repositories' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.credential_broker_b1_workspaces (workspace_id, allowed_repositories)
  VALUES (p_workspace_id, p_allowed_repositories)
  ON CONFLICT (workspace_id) DO UPDATE
    SET allowed_repositories = EXCLUDED.allowed_repositories;

  -- Re-listing a workspace restores active retention for current members' B-11 notices.
  UPDATE public.credential_broker_b11_notices n
     SET member_left_at = NULL
   WHERE n.workspace_id = p_workspace_id
     AND n.member_left_at IS NOT NULL
     AND EXISTS (
       SELECT 1
         FROM public.workspace_members wm
        WHERE wm.workspace_id = p_workspace_id
          AND wm.user_id = n.user_id
     );
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_credential_broker_b1_workspace(uuid, text[])
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.upsert_credential_broker_b1_workspace(uuid, text[])
  TO service_role;

CREATE OR REPLACE FUNCTION public.remove_credential_broker_b1_workspace(
  p_workspace_id uuid
)
  RETURNS boolean
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_deleted boolean := false;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'credential_broker: workspace_id required' USING ERRCODE = '22023';
  END IF;

  DELETE FROM public.credential_broker_b1_workspaces
   WHERE workspace_id = p_workspace_id;
  v_deleted := FOUND;

  -- Start the 2-year L.1471-1 retention clock on active B-11 notices when a workspace leaves the B-1 allowlist.
  UPDATE public.credential_broker_b11_notices
     SET member_left_at = now()
   WHERE workspace_id = p_workspace_id
     AND member_left_at IS NULL;

  RETURN v_deleted;
END;
$$;

REVOKE ALL ON FUNCTION public.remove_credential_broker_b1_workspace(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.remove_credential_broker_b1_workspace(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.add_credential_broker_b1_personnel(
  p_user_id uuid
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'credential_broker: user_id required' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.credential_broker_b1_personnel (user_id)
  VALUES (p_user_id)
  ON CONFLICT (user_id) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.add_credential_broker_b1_personnel(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.add_credential_broker_b1_personnel(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.remove_credential_broker_b1_personnel(
  p_user_id uuid
)
  RETURNS boolean
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'credential_broker: user_id required' USING ERRCODE = '22023';
  END IF;

  DELETE FROM public.credential_broker_b1_personnel
   WHERE user_id = p_user_id;
  RETURN FOUND;
END;
$$;

REVOKE ALL ON FUNCTION public.remove_credential_broker_b1_personnel(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.remove_credential_broker_b1_personnel(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.record_credential_broker_b11_notice(
  p_user_id uuid,
  p_workspace_id uuid,
  p_notice_version text
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL OR p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'credential_broker: user_id and workspace_id required' USING ERRCODE = '22023';
  END IF;
  IF p_notice_version IS NULL OR p_notice_version !~ '^b11-v[0-9]+(\.[0-9]+)?$' THEN
    RAISE EXCEPTION 'credential_broker: invalid notice_version' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1
      FROM public.workspace_members wm
     WHERE wm.workspace_id = p_workspace_id
       AND wm.user_id = p_user_id
  ) THEN
    RAISE EXCEPTION 'credential_broker: user is not a member of workspace' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.credential_broker_b11_notices (user_id, workspace_id, notice_version, recorded_at, member_left_at)
  VALUES (p_user_id, p_workspace_id, p_notice_version, now(), NULL)
  ON CONFLICT (user_id, workspace_id) DO UPDATE
    SET notice_version = EXCLUDED.notice_version,
        recorded_at = now(),
        member_left_at = NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.record_credential_broker_b11_notice(uuid, uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_credential_broker_b11_notice(uuid, uuid, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.erase_credential_broker_b1_b11_user(
  p_user_id uuid
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_personnel bigint := 0;
  v_notices bigint := 0;
  v_workspaces bigint := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL THEN
    RETURN jsonb_build_object(
      'personnel_deleted', 0,
      'notices_deleted', 0,
      'workspaces_deleted', 0
    );
  END IF;

  DELETE FROM public.credential_broker_b1_personnel
   WHERE user_id = p_user_id;
  GET DIAGNOSTICS v_personnel = ROW_COUNT;

  DELETE FROM public.credential_broker_b11_notices
   WHERE user_id = p_user_id;
  GET DIAGNOSTICS v_notices = ROW_COUNT;

  -- Clean memberless solo workspace allowlist row (workspace_id === user_id; orphan workspace row survives erasure per mig 065).
  DELETE FROM public.credential_broker_b1_workspaces w
   WHERE w.workspace_id = p_user_id
     AND NOT EXISTS (
       SELECT 1
         FROM public.workspace_members wm
        WHERE wm.workspace_id = p_user_id
     );
  GET DIAGNOSTICS v_workspaces = ROW_COUNT;

  RETURN jsonb_build_object(
    'personnel_deleted', v_personnel,
    'notices_deleted', v_notices,
    'workspaces_deleted', v_workspaces
  );
END;
$$;

REVOKE ALL ON FUNCTION public.erase_credential_broker_b1_b11_user(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.erase_credential_broker_b1_b11_user(uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.purge_credential_broker_b11_notices()
  RETURNS bigint
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_deleted bigint := 0;
BEGIN
  IF auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'credential_broker: service role only' USING ERRCODE = '42501';
  END IF;

  -- Step 1: Clear member_left_at where the user is currently a member of an active B-1 workspace (rejoin / re-list).
  UPDATE public.credential_broker_b11_notices n
     SET member_left_at = NULL
   WHERE n.member_left_at IS NOT NULL
     AND EXISTS (
       SELECT 1
         FROM public.workspace_members wm
         JOIN public.credential_broker_b1_workspaces w
           ON w.workspace_id = wm.workspace_id
        WHERE wm.user_id = n.user_id
          AND wm.workspace_id = n.workspace_id
     );

  -- Step 2: Stamp member_left_at where no active (workspace_members join credential_broker_b1_workspaces) row exists.
  UPDATE public.credential_broker_b11_notices n
     SET member_left_at = now()
   WHERE n.member_left_at IS NULL
     AND NOT EXISTS (
       SELECT 1
         FROM public.workspace_members wm
         JOIN public.credential_broker_b1_workspaces w
           ON w.workspace_id = wm.workspace_id
        WHERE wm.user_id = n.user_id
          AND wm.workspace_id = n.workspace_id
     );

  -- Step 3: Delete rows whose post-membership / post-delist 2-year L.1471-1 period has elapsed while still inactive.
  DELETE FROM public.credential_broker_b11_notices n
   WHERE n.member_left_at IS NOT NULL
     AND n.member_left_at <= now() - interval '2 years'
     AND NOT EXISTS (
       SELECT 1
         FROM public.workspace_members wm
         JOIN public.credential_broker_b1_workspaces w
           ON w.workspace_id = wm.workspace_id
        WHERE wm.user_id = n.user_id
          AND wm.workspace_id = n.workspace_id
     );
  GET DIAGNOSTICS v_deleted = ROW_COUNT;

  RETURN v_deleted;
END;
$$;

REVOKE ALL ON FUNCTION public.purge_credential_broker_b11_notices()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.purge_credential_broker_b11_notices()
  TO service_role;

-- =====================================================================
-- 6. Daily pg_cron retention sweep (04:00 UTC, Code du travail L.1471-1)
-- =====================================================================

DO $$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL AND to_regclass('cron.job') IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'credential_broker_b11_retention_purge') THEN
      PERFORM cron.unschedule('credential_broker_b11_retention_purge');
    END IF;
    PERFORM cron.schedule(
      'credential_broker_b11_retention_purge',
      '0 4 * * *',
      $cron$ SELECT public.purge_credential_broker_b11_notices(); $cron$
    );
  END IF;
EXCEPTION WHEN duplicate_object THEN
  NULL;
END $$;
