-- 196_workspace_tree_erasure_retained_and_paging.down.sql
-- Reverts 196 back to the 195 shape: the 195 signatures and bodies of the six RPCs (mark_done included: 196's
-- writes workspace_tree_erasure_hosts), the single-column index, no retained_reason column, no
-- workspace_tree_erasure_hosts table, and neither 196-only RPC (the touch_workspace_tree_erasure_host heartbeat,
-- revoke_workspace_invitations_for_erasure). REFUSES (R3-5 c) while
--   - any retained row exists: dropping the column turns a request that was kept for co-members into an ordinary
--     open request, which every host's reconciler would then reap, erasing the co-members' working data; or
--   - any NON-retained request has a co-member row (a workspace_members row of another user): under 195 a request
--     row alone proves owner-gone once the owner's user rows are gone, so every host would reap that workspace too.
-- It runs as ONE transaction (BEGIN ... COMMIT): the ACCESS EXCLUSIVE lock on the requests table and the SHARE lock
-- on workspace_members (no member can be added) are taken before the checks and held through the ALTER, so neither
-- condition can start to hold between the check and the drop. (The migration runner
-- never runs down files; this is applied by hand. After a revert the file is gone from main: run it from the PR's
-- merge commit, then delete its _schema_migrations row; see the reconciler runbook's rollback section.)
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 196_workspace_tree_erasure_retained_and_paging.down.sql

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.workspace_tree_erasure_requests') IS NOT NULL THEN
    -- Lock first: a row inserted between the check and the drop would otherwise lose its retained marker.
    LOCK TABLE public.workspace_tree_erasure_requests IN ACCESS EXCLUSIVE MODE;
    LOCK TABLE public.workspace_members IN SHARE MODE;
    -- Nested, not AND-ed: plpgsql plans the whole IF expression, so the column read must sit behind its own IF.
    IF EXISTS (
         SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_requests' AND column_name = 'retained_reason') THEN
      IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests WHERE retained_reason IS NOT NULL) THEN
        RAISE EXCEPTION '196 down refused: workspace_tree_erasure_requests holds retained rows (workspaces kept for co-members); dropping retained_reason would make every host reap them.';
      END IF;
      -- R3-5 (c): the owner's own member row is not a co-member (it exists only while the owner's user rows do).
      IF EXISTS (
           SELECT 1 FROM public.workspace_tree_erasure_requests r
            WHERE r.retained_reason IS NULL
              AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id)) THEN
        RAISE EXCEPTION '196 down refused: a non-retained workspace_tree_erasure_requests row has a co-member (workspace_members); under 195 a request row proves owner-gone, so every host would reap the co-members'' workspace.';
      END IF;
    END IF;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.record_workspace_tree_erasure_request(uuid, text);
DROP FUNCTION IF EXISTS public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid);

-- 195 bodies, verbatim.
CREATE OR REPLACE FUNCTION public.record_workspace_tree_erasure_request(p_workspace_id uuid)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'record_workspace_tree_erasure_request: workspace id is required';
  END IF;
  INSERT INTO public.workspace_tree_erasure_requests (workspace_id)
  VALUES (p_workspace_id)
  ON CONFLICT (workspace_id) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.record_workspace_tree_erasure_request(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_workspace_tree_erasure_request(uuid) TO service_role;

COMMENT ON FUNCTION public.record_workspace_tree_erasure_request(uuid) IS
  '#13364: service-role idempotent insert of one erasure request; keeps the first requested_at.';

CREATE OR REPLACE FUNCTION public.list_workspace_tree_erasure_open(
  p_host_key text,
  p_limit    int
)
  RETURNS TABLE (workspace_id uuid, requested_at timestamptz)
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_host_key IS NULL OR p_host_key !~ '^web-[0-9]+$' THEN
    RAISE EXCEPTION 'list_workspace_tree_erasure_open: host key must match ^web-[0-9]+$';
  END IF;
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
    RAISE EXCEPTION 'list_workspace_tree_erasure_open: limit must be between 1 and 100';
  END IF;
  RETURN QUERY
  SELECT r.workspace_id, r.requested_at
    FROM public.workspace_tree_erasure_requests r
   WHERE NOT EXISTS (
           SELECT 1 FROM public.workspace_tree_erasure_done d
            WHERE d.workspace_id = r.workspace_id AND d.host_key = p_host_key)
   ORDER BY r.requested_at, r.workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.list_workspace_tree_erasure_open(text, int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_workspace_tree_erasure_open(text, int) TO service_role;

COMMENT ON FUNCTION public.list_workspace_tree_erasure_open(text, int) IS
  '#13364: service-role list of at most p_limit open requests lacking the given host''s done row, oldest first.';

CREATE OR REPLACE FUNCTION public.finalize_workspace_tree_erasure(p_roster text[])
  RETURNS TABLE (finalized int, mismatch_host_keys text[])
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_finalized int := 0;
  v_mismatch  text[];
BEGIN
  IF p_roster IS NULL OR cardinality(p_roster) = 0 THEN
    RETURN QUERY SELECT 0, ARRAY[]::text[];
    RETURN;
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_roster) k WHERE k IS NULL OR k !~ '^web-[0-9]+$') THEN
    RAISE EXCEPTION 'finalize_workspace_tree_erasure: every roster key must match ^web-[0-9]+$';
  END IF;

  SELECT COALESCE(array_agg(DISTINCT d.host_key ORDER BY d.host_key), ARRAY[]::text[]) INTO v_mismatch
    FROM public.workspace_tree_erasure_done d
   WHERE NOT (d.host_key = ANY (p_roster));

  WITH fin AS (
    SELECT r.workspace_id
      FROM public.workspace_tree_erasure_requests r
     WHERE NOT EXISTS (
             SELECT 1 FROM unnest(p_roster) k
              WHERE NOT EXISTS (
                      SELECT 1 FROM public.workspace_tree_erasure_done d
                       WHERE d.workspace_id = r.workspace_id AND d.host_key = k))
  ), dd AS (
    DELETE FROM public.workspace_tree_erasure_done d
     WHERE d.workspace_id IN (SELECT fin.workspace_id FROM fin)
        OR NOT EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests r2 WHERE r2.workspace_id = d.workspace_id)
    RETURNING d.workspace_id
  ), dr AS (
    DELETE FROM public.workspace_tree_erasure_requests r
     WHERE r.workspace_id IN (SELECT fin.workspace_id FROM fin)
    RETURNING r.requested_at
  ), b AS (
    SELECT CASE
             WHEN now() - dr.requested_at < interval '1 hour'  THEN 'lt_1h'
             WHEN now() - dr.requested_at < interval '24 hours' THEN 'lt_24h'
             WHEN now() - dr.requested_at < interval '7 days'  THEN 'lt_7d'
             WHEN now() - dr.requested_at < interval '20 days' THEN 'lt_20d'
             ELSE 'ge_20d'
           END AS bucket
      FROM dr
  ), c AS (
    INSERT INTO public.workspace_tree_erasure_counts AS k (month, bucket, count)
    SELECT date_trunc('month', now() AT TIME ZONE 'UTC')::date, b.bucket, count(*) FROM b GROUP BY b.bucket
    ON CONFLICT (month, bucket) DO UPDATE SET count = k.count + EXCLUDED.count
  )
  SELECT count(*)::int INTO v_finalized FROM dr;

  RETURN QUERY SELECT v_finalized, v_mismatch;
END;
$$;

REVOKE ALL ON FUNCTION public.finalize_workspace_tree_erasure(text[])
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_workspace_tree_erasure(text[]) TO service_role;

COMMENT ON FUNCTION public.finalize_workspace_tree_erasure(text[]) IS
  '#13364: service-role finalize. Deletes each request whose every roster key has a done row, its done '
  'rows, and bumps workspace_tree_erasure_counts in one statement. An empty roster finalizes nothing. '
  'Returns the count finalized and the done-row host keys outside the roster.';

CREATE OR REPLACE FUNCTION public.workspace_tree_erasure_owner_gone(p_workspace_id uuid)
  RETURNS boolean
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'workspace_tree_erasure_owner_gone: workspace id is required';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users u WHERE u.id = p_workspace_id)
     OR EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = p_workspace_id) THEN
    RETURN false;
  END IF;
  IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests r WHERE r.workspace_id = p_workspace_id) THEN
    RETURN true; -- written by account-delete for this very user id: a deleted account's solo workspace
  END IF;
  RETURN NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = p_workspace_id);
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) IS
  '#13364: service-role proof that an account is gone: no auth.users / public.users row (checked first), '
  'then a request row is trusted, else no workspace_members may remain. Does not read workspaces / '
  'organizations (kept as orphans, mig 065).';

CREATE OR REPLACE FUNCTION public.workspace_tree_erasure_open_ages(
  p_roster text[],
  p_limit  int
)
  RETURNS TABLE (age_seconds bigint, owner_gone boolean, missing_host_keys text[])
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
    RAISE EXCEPTION 'workspace_tree_erasure_open_ages: limit must be between 1 and 100';
  END IF;
  RETURN QUERY
  SELECT GREATEST(0, floor(extract(epoch FROM (now() - r.requested_at))))::bigint,
         public.workspace_tree_erasure_owner_gone(r.workspace_id),
         ARRAY(SELECT k FROM unnest(COALESCE(p_roster, ARRAY[]::text[])) k
                WHERE NOT EXISTS (
                        SELECT 1 FROM public.workspace_tree_erasure_done d
                         WHERE d.workspace_id = r.workspace_id AND d.host_key = k)
                ORDER BY k)
    FROM public.workspace_tree_erasure_requests r
   ORDER BY r.requested_at, r.workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) IS
  '#13364: service-role age reader: per open request (oldest first) its age in seconds, whether the owner '
  'is gone, and the roster keys still lacking a done row. Carries no workspace id.';

CREATE OR REPLACE FUNCTION public.mark_workspace_tree_erasure_done(
  p_workspace_id uuid,
  p_host_key     text
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'mark_workspace_tree_erasure_done: workspace id is required';
  END IF;
  IF p_host_key IS NULL OR p_host_key !~ '^web-[0-9]+$' THEN
    RAISE EXCEPTION 'mark_workspace_tree_erasure_done: host key must match ^web-[0-9]+$';
  END IF;
  INSERT INTO public.workspace_tree_erasure_done (workspace_id, host_key)
  SELECT r.workspace_id, p_host_key
    FROM public.workspace_tree_erasure_requests r
   WHERE r.workspace_id = p_workspace_id
  ON CONFLICT (workspace_id, host_key) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text) TO service_role;

COMMENT ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text) IS
  '#13364: service-role insert of one host''s done row for an existing request (idempotent).';

-- The 196-only RPCs (R3-1 heartbeat, R3-5 a invitation revoke): 195 has neither.
DROP FUNCTION IF EXISTS public.touch_workspace_tree_erasure_host(text);
DROP FUNCTION IF EXISTS public.revoke_workspace_invitations_for_erasure(uuid);

-- Only after mark_done and the heartbeat no longer write it.
DROP TABLE IF EXISTS public.workspace_tree_erasure_hosts;

CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_idx
  ON public.workspace_tree_erasure_requests (requested_at);
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_ws_idx;

ALTER TABLE public.workspace_tree_erasure_requests DROP COLUMN IF EXISTS retained_reason;

COMMIT;
