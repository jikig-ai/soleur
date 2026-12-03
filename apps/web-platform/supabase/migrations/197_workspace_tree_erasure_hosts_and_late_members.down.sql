-- 197_workspace_tree_erasure_hosts_and_late_members.down.sql
-- Reverts 197 back to the 196 shape: the 196 bodies of list_open, owner_gone and open_ages, the 196 finalize (its
-- two-column return type: the 197 function is dropped first), the 196 (full, non-partial) keyset index, and none of
-- the 197-only objects (workspace_tree_erasure_hosts, the touch_workspace_tree_erasure_host heartbeat,
-- revoke_invitations_and_read_members, the workspace_tree_erasure_user_rows_gone helper, the pending-invitation
-- index). REFUSES (R3-5 c) while any NON-retained request has a co-member row (a workspace_members row of another
-- user): under 196 a non-retained request row alone proves owner-gone once the owner's user rows are gone, and 196's
-- list_open does not read workspace_members, so every host would reap that workspace, erasing the co-members' working
-- data. (Retained rows are safe under 196: it excludes them everywhere.) It runs as ONE transaction (BEGIN ... COMMIT):
-- the ACCESS EXCLUSIVE lock on the requests table and the SHARE lock on workspace_members (no member can be added) are
-- taken before the check and held through the function swap, so the condition cannot start to hold between the check
-- and the swap. (The migration runner never runs down files; this is applied by hand, BEFORE 196's down. After a
-- revert the file is gone from main: run it from the PR's merge commit, then delete its _schema_migrations row; see
-- the reconciler runbook's rollback section.)
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 197_workspace_tree_erasure_hosts_and_late_members.down.sql

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.workspace_tree_erasure_requests') IS NOT NULL AND to_regclass('public.workspace_members') IS NOT NULL THEN
    -- Lock first: a member added between the check and the swap would otherwise be reaped by every host.
    LOCK TABLE public.workspace_tree_erasure_requests IN ACCESS EXCLUSIVE MODE;
    LOCK TABLE public.workspace_members IN SHARE MODE;
    -- The owner's own member row is not a co-member (it exists only while the owner's user rows do).
    IF EXISTS (
         SELECT 1 FROM public.workspace_tree_erasure_requests r
          WHERE r.retained_reason IS NULL
            AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id)) THEN
      RAISE EXCEPTION '197 down refused: a non-retained workspace_tree_erasure_requests row has a co-member (workspace_members); under 196 a request row proves owner-gone, so every host would reap the co-members'' workspace. Wait until the member leaves, or re-land the code (its finalize marks the request retained), then run this file again.';
    END IF;
  END IF;
END $$;

-- 196 bodies, verbatim.
DROP FUNCTION IF EXISTS public.finalize_workspace_tree_erasure(text[]);

CREATE FUNCTION public.finalize_workspace_tree_erasure(p_roster text[])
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

  -- CTO D4: a recent done row from a host this roster does not know means this roster is stale.
  IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_done d WHERE NOT (d.host_key = ANY (p_roster)) AND d.done_at > now() - interval '24 hours') THEN
    RETURN QUERY SELECT 0, v_mismatch;
    RETURN;
  END IF;

  WITH fin AS (
    SELECT r.workspace_id
      FROM public.workspace_tree_erasure_requests r
     WHERE r.retained_reason IS NULL
       AND NOT EXISTS (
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
  '#13364 / PR #13387: service-role finalize. Deletes each non-retained request whose every roster key has a '
  'done row, its done rows, and bumps workspace_tree_erasure_counts in one statement. An empty roster, or a '
  'done row < 24 h from a host outside the roster, finalizes nothing. Returns the count and the outside host keys.';

CREATE OR REPLACE FUNCTION public.list_workspace_tree_erasure_open(
  p_host_key           text,
  p_limit              int,
  p_after_requested_at timestamptz DEFAULT NULL,
  p_after_workspace_id uuid DEFAULT NULL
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
  IF (p_after_requested_at IS NULL) <> (p_after_workspace_id IS NULL) THEN
    RAISE EXCEPTION 'list_workspace_tree_erasure_open: the cursor needs both after_requested_at and after_workspace_id, or neither';
  END IF;
  RETURN QUERY
  SELECT r.workspace_id, r.requested_at
    FROM public.workspace_tree_erasure_requests r
   WHERE r.retained_reason IS NULL
     AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id)
     AND NOT EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id)
     AND (p_after_requested_at IS NULL OR (r.requested_at, r.workspace_id) > (p_after_requested_at, p_after_workspace_id))
     AND NOT EXISTS (
           SELECT 1 FROM public.workspace_tree_erasure_done d
            WHERE d.workspace_id = r.workspace_id AND d.host_key = p_host_key)
   ORDER BY r.requested_at, r.workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid) TO service_role;

COMMENT ON FUNCTION public.list_workspace_tree_erasure_open(text, int, timestamptz, uuid) IS
  '#13364 / PR #13387: service-role list of at most p_limit non-retained, owner-gone requests lacking the given '
  'host''s done row, oldest first, strictly after the optional (requested_at, workspace_id) keyset cursor.';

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
  IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests r WHERE r.workspace_id = p_workspace_id AND r.retained_reason IS NULL) THEN
    RETURN true; -- written by account-delete for this very user id, which found no other member
  END IF;
  RETURN NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = p_workspace_id);
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) IS
  '#13364 / PR #13387: service-role proof that an account is gone: no auth.users / public.users row (checked '
  'first), then a non-retained request row is trusted, else no workspace_members may remain.';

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
  SELECT a.x_age, a.x_gone, a.x_missing
    FROM (
      SELECT GREATEST(0, floor(extract(epoch FROM (now() - r.requested_at))))::bigint AS x_age,
             (NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id) AND NOT EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id)) AS x_gone,
             ARRAY(SELECT k FROM unnest(COALESCE(p_roster, ARRAY[]::text[])) k
                    WHERE NOT EXISTS (
                            SELECT 1 FROM public.workspace_tree_erasure_done d
                             WHERE d.workspace_id = r.workspace_id AND d.host_key = k)
                    ORDER BY k) AS x_missing,
             r.requested_at AS x_requested_at,
             r.workspace_id AS x_workspace_id
        FROM public.workspace_tree_erasure_requests r
       WHERE r.retained_reason IS NULL
    ) a
   ORDER BY a.x_gone DESC, a.x_requested_at, a.x_workspace_id
   LIMIT p_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) IS
  '#13364 / PR #13387: service-role age reader over non-retained requests, owner-gone first then oldest first: '
  'age in seconds, whether the owner is gone, and the roster keys still lacking a done row. No workspace id.';

-- The 197-only RPCs, after every function that calls the helper is back to its 196 body.
DROP FUNCTION IF EXISTS public.touch_workspace_tree_erasure_host(text);
DROP FUNCTION IF EXISTS public.revoke_invitations_and_read_members(uuid);
DROP FUNCTION IF EXISTS public.workspace_tree_erasure_user_rows_gone(uuid);

-- Only after the heartbeat and finalize no longer read or write it.
DROP TABLE IF EXISTS public.workspace_tree_erasure_hosts;

DROP INDEX IF EXISTS public.workspace_invitations_pending_workspace_idx;

-- 196's keyset index covered every row.
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_ws_idx;
CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx
  ON public.workspace_tree_erasure_requests (requested_at, workspace_id);

COMMIT;
