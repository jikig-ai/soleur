-- 196_workspace_tree_erasure_retained_and_paging.sql
-- PR #13387 review (CTO D3/D4, CLO co-member erasure ruling 2026-12-02) on top of migration 195 (#13364).
--
-- Why a new migration: 195 is already applied to the shared dev database, so it is never edited in place.
-- This migration changes the 195 ledger in four ways:
--
--   1. retained_reason (CLO, overriding CTO D1 when members remain): when an account is deleted while OTHER
--      members still belong to the deleted user's workspace (workspace_id = the user's id, mig 053 N2), the
--      workspace tree, git-data store and session transcripts are NOT reaped, because they are the co-members'
--      working data too. account-delete then records the request with a terminal retained_reason
--      ('workspace_has_members'). A retained row is excluded from list_open, open_ages, finalize and the counter,
--      so no host reaps it and nothing escalates on it. owner_gone no longer trusts a retained row as provenance
--      (it falls through to the workspace_members check, which stays FALSE while members remain).
--   2. list_open filters owner-gone requests itself (inline anti-joins on auth.users / public.users, not the
--      plpgsql owner_gone call per row) and pages by a keyset cursor (requested_at, workspace_id), so a batch of
--      requests that keep failing (or whose owner still exists) can never starve the rest (CTO D3). The old
--      (text, int) signature is DROPped first: a leftover overload makes a PostgREST call ambiguous. The cursor
--      params DEFAULT NULL, so a caller still sending only (p_host_key, p_limit) during a rolling deploy resolves.
--   3. open_ages excludes retained rows and orders owner-gone requests FIRST (CTO D3), so the 100-row window
--      the 20d/28d escalation reads can never be filled by requests whose owner still exists.
--   4. finalize refuses (finalizes nothing, still reports the mismatch) while a done row younger than 24 hours
--      names a host outside the caller's roster (CTO D4): that host is live and this host's roster is stale,
--      so finalizing now would close a request the missing host has not been asked about.
-- The composite index (requested_at, workspace_id) serves the keyset and replaces the single-column one.
--
-- LAWFUL_BASIS: legal obligation, Art. 6(1)(c) (completing on every web host the Art. 17 erasure the subject requested), unchanged from migration 195; a retained row (retained_reason set) records that the deleted user's workspace was kept because co-members still use it, ruled by the CLO agent 2026-12-02 (co-member erasure, PR #13387). The disclosure (PP 4.16, PP 4.11, DPD 10.3(b), GDPR Policy 3.18, Art. 30 PA-39) lands in the same PR. Nothing here edits any legal document.
-- RETENTION: unchanged from migration 195 for a non-retained request (kept until every roster host has a done row, then deleted with its done rows; never removed on a timer); a retained row (retained_reason set) holds only the workspace id, the request time and one closed reason word, is never removed on a timer, and is kept until the co-member erasure follow-up (F1) erases the retained workspace; the monthly counter holds no identifier and never counts a retained row.

DO $$
BEGIN
  IF to_regclass('public.workspace_tree_erasure_requests') IS NULL
     OR to_regclass('public.workspace_tree_erasure_done') IS NULL
     OR to_regclass('public.workspace_tree_erasure_counts') IS NULL
     OR to_regclass('auth.users') IS NULL
     OR to_regclass('public.users') IS NULL
     OR to_regclass('public.workspace_members') IS NULL THEN
    RAISE EXCEPTION 'Migration 196 precondition failed: migration 195''s ledger tables, auth.users, public.users and public.workspace_members must exist.';
  END IF;
END $$;

ALTER TABLE public.workspace_tree_erasure_requests
  ADD COLUMN IF NOT EXISTS retained_reason text NULL
    CONSTRAINT workspace_tree_erasure_requests_retained_reason_check CHECK (retained_reason IN ('workspace_has_members'));

COMMENT ON COLUMN public.workspace_tree_erasure_requests.retained_reason IS
  'PR #13387 (CLO): NULL = an erasure every roster host must perform. ''workspace_has_members'' = terminal: the '
  'workspace was kept because co-members remain; excluded from list/ages/finalize/counts. Never purged on a timer.';

-- The keyset (requested_at, workspace_id) of list_open and the ORDER BY of open_ages.
CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx
  ON public.workspace_tree_erasure_requests (requested_at, workspace_id);
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_idx;

-- ---------------------------------------------------------------------------
-- record_workspace_tree_erasure_request(workspace, retained_reason)
-- Keeps the FIRST requested_at. A retried deletion updates ONLY retained_reason: the membership verdict of the
-- latest attempt is the current truth (members left -> NULL, the tree is reaped; members joined -> retained).
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.record_workspace_tree_erasure_request(uuid);

CREATE FUNCTION public.record_workspace_tree_erasure_request(
  p_workspace_id    uuid,
  p_retained_reason text DEFAULT NULL
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'record_workspace_tree_erasure_request: workspace id is required';
  END IF;
  INSERT INTO public.workspace_tree_erasure_requests AS r (workspace_id, retained_reason)
  VALUES (p_workspace_id, p_retained_reason)
  ON CONFLICT (workspace_id) DO UPDATE SET retained_reason = EXCLUDED.retained_reason
   WHERE r.retained_reason IS DISTINCT FROM EXCLUDED.retained_reason;
END;
$$;

REVOKE ALL ON FUNCTION public.record_workspace_tree_erasure_request(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_workspace_tree_erasure_request(uuid, text) TO service_role;

COMMENT ON FUNCTION public.record_workspace_tree_erasure_request(uuid, text) IS
  '#13364 / PR #13387: service-role upsert of one erasure request; keeps the first requested_at and records '
  'the latest attempt''s retained_reason (NULL = reap everywhere, workspace_has_members = kept for co-members).';

-- ---------------------------------------------------------------------------
-- list_workspace_tree_erasure_open(host_key, limit, after_requested_at, after_workspace_id)
-- At most p_limit NON-retained, owner-gone requests that lack THIS host's done row, strictly after the keyset
-- cursor when one is given, oldest first.
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.list_workspace_tree_erasure_open(text, int);

CREATE FUNCTION public.list_workspace_tree_erasure_open(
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

-- ---------------------------------------------------------------------------
-- finalize_workspace_tree_erasure(roster) -> (finalized, mismatch_host_keys). Same signature as 195.
-- Adds: a retained row is never finalized nor counted; a done row < 24 h from a host outside p_roster makes
-- the call finalize NOTHING (the mismatch is still returned, the caller emits roster-mismatch).
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_owner_gone(workspace). Same signature as 195. Only a NON-retained request row is
-- provenance; a retained row falls through to the workspace_members check (FALSE while members remain).
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_open_ages(roster, limit). Same signature as 195. Non-retained requests only, owner-gone
-- FIRST, then oldest first. owner_gone is computed inline (the same anti-joins as list_open). No workspace id.
-- The subquery aliases are x_-prefixed: an unqualified name equal to an OUT column would be ambiguous in plpgsql.
-- ---------------------------------------------------------------------------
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
