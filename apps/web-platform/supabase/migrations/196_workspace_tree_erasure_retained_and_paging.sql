-- 196_workspace_tree_erasure_retained_and_paging.sql
-- PR #13387 review (CTO D3/D4, CLO co-member erasure ruling 2026-12-02) on top of migration 195 (#13364).
--
-- Why a new migration: 195 is already applied to the shared dev database, so it is never edited in place.
-- This migration changes the 195 ledger in eight ways:
--
--   1. retained_reason (CLO, overriding CTO D1 when members remain): when an account is deleted while OTHER
--      members still belong to the deleted user's workspace (workspace_id = the user's id, mig 053 N2), the
--      workspace tree, git-data store and session transcripts are NOT reaped, because they are the co-members'
--      working data too. account-delete then records the request with a terminal retained_reason
--      ('workspace_has_members'). A retained row is excluded from list_open, open_ages, finalize and the counter,
--      so no host reaps it and nothing escalates on it.
--   2. list_open filters owner-gone requests itself (inline anti-joins on auth.users / public.users, not the
--      plpgsql owner_gone call per row) and pages by a keyset cursor (requested_at, workspace_id), so a batch of
--      requests that keep failing (or whose owner still exists) can never starve the rest (CTO D3). The old
--      (text, int) signature is DROPped first: a leftover overload makes a PostgREST call ambiguous. The cursor
--      params DEFAULT NULL, so a caller still sending only (p_host_key, p_limit) during a rolling deploy resolves.
--   3. open_ages excludes retained rows and reads owner-gone and owner-present requests in SEPARATE bounded windows
--      (CTO D3, fix-round R2): the 20d/28d escalation's window can never be filled by requests whose owner still
--      exists, and the 24 h request-stale-owner warning can never be starved by a backlog of owner-gone ones.
--   4. finalize refuses (finalizes nothing, still reports the mismatch) while a host outside the caller's roster
--      was seen in the last 24 hours (CTO D4): that host is running ticks and this host's roster is stale, so
--      finalizing now would close a request the missing host has not been asked about. Liveness is read from a new
--      table, workspace_tree_erasure_hosts (host_key, last_seen_at), refreshed by every running tick's heartbeat
--      (touch_workspace_tree_erasure_host, R3-1: written at most once an hour per host) and by
--      mark_workspace_tree_erasure_done, and never deleted by finalize (R2-2): done rows are not evidence, because
--      finalize deletes them, and a host that reaped nothing recently is still a live host that was never asked.
--   5. A member present NOW keeps a workspace from being reaped (R2-1). owner_gone, the list_open anti-joins and
--      open_ages' owner-gone flag all require that no workspace_members row keys on the workspace. account-delete
--      read the membership once before deleting; a member who joins after that read (an invitation accepted
--      mid-deletion) can only be seen here. The deleted user's own row cannot be the one found: workspace_members
--      .user_id references public.users ON DELETE RESTRICT, so it is gone before public.users is (mig 053), and
--      every owner-gone check already requires that public.users row to be gone.
--   6. The keyset filter is written without an OR, so a generic plan can still use the index (performance review).
--   7. finalize first marks RETAINED ('workspace_has_members') every non-retained request whose owner's user rows
--      are gone while a workspace_members row exists (R3-5 b): a member who joined after account-delete's last
--      membership read. Such a request can never be owner-gone, so without this it would stay open forever and
--      warn request-stale-owner on every host. The hosts that already reaped keep their done rows as the record.
--   8. revoke_workspace_invitations_for_erasure (R3-5 a): account-delete revokes the pending invitations of the
--      deleted user's own workspace before its last membership read. accept_workspace_invitation (mig 090) locks
--      the invitation row FOR UPDATE and refuses a revoked one, so no invitation pending at the revoke can turn into
--      a member row after it: an accept that committed first shows in that read, any later accept of it is refused.
--      A NEW invitation created after the revoke (in the solo case only the deleted user, the sole owner, can create
--      one) and accepted is not refused; finalize marks that request RETAINED (item 7).
-- The composite index (requested_at, workspace_id), partial on non-retained rows, serves list_open's keyset and
-- replaces the single-column one. open_ages sorts in memory (it orders by a computed flag), finalize scans.
--
-- LAWFUL_BASIS: legal obligation, Art. 6(1)(c) (completing on every web host the Art. 17 erasure the subject requested), unchanged from migration 195; a retained row (retained_reason set, at deletion or by finalize) records that the deleted user's workspace was kept because co-members still use it (CLO ruling 2026-12-02, co-member erasure, PR #13387), and its basis is also Art. 6(1)(c): it records that erasure was requested and how the request was answered (Art. 12(3) and 12(4)), and it is the pointer that lets the erasure complete once the workspace has no member left (#13418); CLO working position, subject to counsel review, fallback Art. 6(1)(f) with an LIA owed (Art. 30 PA-39, Lawful basis). The disclosure (PP 4.16, PP 4.11, DPD 10.3(b), GDPR Policy 3.18 and Section 10 item 14, Art. 30 PA-39) lands in the same PR. workspace_tree_erasure_hosts holds no personal data (a web host roster key and the time that host last ran a tick or confirmed a reap); it exists so that the same erasure cannot be closed while a live host was never asked. revoke_workspace_invitations_for_erasure only sets revoked_at on the deleted user's own workspace's pending invitations as a step of that same erasure; it adds no personal data. Nothing here edits any legal document.
-- RETENTION: unchanged from migration 195 for a non-retained request (kept until every roster host has a done row, then deleted with its done rows; never removed on a timer); a retained row (retained_reason set) holds only the workspace id, the request time and one closed reason word, is never removed on a timer, and is kept, with any done rows written before finalize marked it retained, until the co-member erasure follow-up (F1, #13418) erases the retained workspace; the monthly counter holds no identifier and never counts a retained row; workspace_tree_erasure_hosts keeps one row per web host key (no identifier of a person), refreshed in place by each running tick (at most hourly), never deleted by finalize nor on a timer; a retired host's row ages out of the 24-hour guard on its own and may be deleted with that host's destruction record.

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

-- The keyset (requested_at, workspace_id) of list_open, over the non-retained rows only (list_open reads nothing
-- else; retained rows are never purged, so a full index would grow with rows no reader walks). open_ages orders by
-- a computed owner-gone flag first and sorts in memory; it does not use this index.
CREATE INDEX IF NOT EXISTS workspace_tree_erasure_requests_requested_at_ws_idx
  ON public.workspace_tree_erasure_requests (requested_at, workspace_id)
  WHERE retained_reason IS NULL;
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_idx;

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_hosts (R2-2, R3-1): the last time each web host ran a tick (the heartbeat, at most hourly)
-- or confirmed a reap. Read by finalize's roster guard; written only by touch_workspace_tree_erasure_host and
-- mark_workspace_tree_erasure_done; never deleted by finalize. Same posture as the 195
-- tables: RLS on, NO policy, every table privilege revoked, reached only through the SECURITY DEFINER RPCs.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.workspace_tree_erasure_hosts (
  host_key     text        PRIMARY KEY CHECK (host_key ~ '^web-[0-9]+$'),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);

-- ADR-303 (api-role grant lint): not a Data API surface, as the 195 tables.
-- soleur:no-data-api: public.workspace_tree_erasure_hosts — service-role RPC-only web-host liveness for the finalize roster guard, no api-role table privilege

ALTER TABLE public.workspace_tree_erasure_hosts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workspace_tree_erasure_hosts FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE public.workspace_tree_erasure_hosts IS
  'PR #13387 (R2-2, R3-1): one row per web host key with the last time that host ran a tick (heartbeat, at most '
  'hourly) or wrote a done row. Written only by touch_workspace_tree_erasure_host and '
  'mark_workspace_tree_erasure_done, read by finalize_workspace_tree_erasure (a host outside the roster seen '
  '< 24 h ago makes finalize refuse). No identifier of a person. RLS on, no policy. Never deleted by finalize.';

-- Seed from the done rows 195 already wrote, so the guard holds from the first finalize after this migration.
INSERT INTO public.workspace_tree_erasure_hosts (host_key, last_seen_at)
SELECT d.host_key, max(d.done_at)
  FROM public.workspace_tree_erasure_done d
 GROUP BY d.host_key
ON CONFLICT (host_key) DO UPDATE SET last_seen_at = GREATEST(public.workspace_tree_erasure_hosts.last_seen_at, EXCLUDED.last_seen_at);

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
-- cursor when one is given, oldest first. Owner-gone = no auth.users / public.users row AND no workspace_members
-- row (R2-1). The cursor is COALESCEd to the bottom of the key space instead of an `IS NULL OR` branch, so the
-- row comparison stays an index condition in a generic plan; the both-or-neither check makes that exact.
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
     AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id)
     AND (r.requested_at, r.workspace_id) > (COALESCE(p_after_requested_at, '-infinity'::timestamptz), COALESCE(p_after_workspace_id, '00000000-0000-0000-0000-000000000000'::uuid))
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
  '#13364 / PR #13387: service-role list of at most p_limit non-retained, owner-gone (no user row, no member '
  'row) requests lacking the given host''s done row, oldest first, strictly after the optional '
  '(requested_at, workspace_id) keyset cursor.';

-- ---------------------------------------------------------------------------
-- mark_workspace_tree_erasure_done(workspace, host_key). Same signature and done-row write as 195; also records
-- the host as seen now (R2-2), even when the request was finalized meanwhile (the host is live either way).
-- ---------------------------------------------------------------------------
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
  INSERT INTO public.workspace_tree_erasure_hosts AS h (host_key, last_seen_at)
  VALUES (p_host_key, now())
  ON CONFLICT (host_key) DO UPDATE SET last_seen_at = GREATEST(h.last_seen_at, EXCLUDED.last_seen_at);
END;
$$;

REVOKE ALL ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text) TO service_role;

COMMENT ON FUNCTION public.mark_workspace_tree_erasure_done(uuid, text) IS
  '#13364 / PR #13387: service-role insert of one host''s done row for an existing request (idempotent); '
  'also records the host as seen now in workspace_tree_erasure_hosts (the finalize roster guard).';

-- ---------------------------------------------------------------------------
-- touch_workspace_tree_erasure_host(host_key) (R3-1): the heartbeat every running tick sends once its host
-- identity is verified, before the pause, the roster checks and the root proof. Without it a host that reaped
-- nothing in 24 h (a new host, a paused or root-unverified one, or simply no deletions) would be invisible to the
-- finalize guard. Written cheaply: a plain UPDATE that only touches a row older than one hour (so at most one write
-- per host per hour), then an INSERT that only adds a missing row. Never ON CONFLICT DO UPDATE ... WHERE.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.touch_workspace_tree_erasure_host(p_host_key text)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_host_key IS NULL OR p_host_key !~ '^web-[0-9]+$' THEN
    RAISE EXCEPTION 'touch_workspace_tree_erasure_host: host key must match ^web-[0-9]+$';
  END IF;
  UPDATE public.workspace_tree_erasure_hosts
     SET last_seen_at = now()
   WHERE host_key = p_host_key
     AND last_seen_at < now() - interval '1 hour';
  INSERT INTO public.workspace_tree_erasure_hosts (host_key, last_seen_at)
  VALUES (p_host_key, now())
  ON CONFLICT (host_key) DO NOTHING;
END;
$$;

REVOKE ALL ON FUNCTION public.touch_workspace_tree_erasure_host(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.touch_workspace_tree_erasure_host(text) TO service_role;

COMMENT ON FUNCTION public.touch_workspace_tree_erasure_host(text) IS
  'PR #13387 (R3-1): service-role heartbeat of one web host into workspace_tree_erasure_hosts, refreshed at most '
  'once an hour (a row older than 1 h is updated, a missing row inserted). Read by the finalize roster guard.';

-- ---------------------------------------------------------------------------
-- revoke_workspace_invitations_for_erasure(workspace) -> revoked count (R3-5 a). account-delete calls it for the
-- deleted user's own workspace (workspace_id = the user's id, mig 053 N2) right before its last membership read.
-- Sets revoked_at on every PENDING invitation (not accepted, declined nor revoked); the mig 085 WORM trigger allows
-- exactly that transition. revoked_by stays NULL: the revocation is the erasure's, not a person's, and the
-- anonymise cascade (mig 085) nulls revoked_by anyway. accept_workspace_invitation (mig 090) reads the row FOR
-- UPDATE and returns 'revoked' for a revoked one, so this UPDATE and an accept serialise on the row lock: an accept
-- that commits first leaves accepted_at set (skipped here) and its member row visible to the following read; an
-- accept that comes later is refused. Expired invitations are revoked too (harmless, and no clock edge to race).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revoke_workspace_invitations_for_erasure(p_workspace_id uuid)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public, pg_temp
AS $$
DECLARE
  v_count integer;
BEGIN
  IF p_workspace_id IS NULL THEN
    RAISE EXCEPTION 'revoke_workspace_invitations_for_erasure: workspace id is required';
  END IF;
  UPDATE public.workspace_invitations i
     SET revoked_at = now()
   WHERE i.workspace_id = p_workspace_id
     AND i.accepted_at IS NULL
     AND i.declined_at IS NULL
     AND i.revoked_at IS NULL;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_workspace_invitations_for_erasure(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_workspace_invitations_for_erasure(uuid) TO service_role;

COMMENT ON FUNCTION public.revoke_workspace_invitations_for_erasure(uuid) IS
  'PR #13387 (R3-5 a): service-role revocation of every pending invitation of one workspace (revoked_at = now(), '
  'revoked_by NULL), run by account-delete before its last membership read so no invitation accepted later can add '
  'a member to a workspace being erased. Returns the number revoked.';

-- ---------------------------------------------------------------------------
-- finalize_workspace_tree_erasure(roster) -> (finalized, mismatch_host_keys). Same signature as 195.
-- Adds: a retained row is never finalized nor counted; a host outside p_roster seen < 24 h ago (hosts table,
-- R2-2) makes the call finalize NOTHING (the mismatch is still returned, the caller emits roster-mismatch).
-- R3-5 (b): before the guard, a non-retained request whose owner's user rows are gone while a workspace_members
-- row exists is marked RETAINED (a member joined after account-delete's last membership read); it could never be
-- owner-gone, so it would otherwise stay open forever and warn request-stale-owner on every host.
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

  -- R3-5 (b): owner rows gone + a member row = a member who joined after account-delete's last read. Retained, so
  -- it leaves the open set (never listed, aged, finalized or counted) like a request retained at deletion time.
  UPDATE public.workspace_tree_erasure_requests r
     SET retained_reason = 'workspace_has_members'
   WHERE r.retained_reason IS NULL
     AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id)
     AND NOT EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id)
     AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id);

  -- The outside hosts: any done row outside the roster, plus any outside host seen in the last 24 hours (whose
  -- done rows a finalize of its own may already have deleted).
  SELECT COALESCE(array_agg(x.host_key ORDER BY x.host_key), ARRAY[]::text[]) INTO v_mismatch
    FROM (SELECT d.host_key FROM public.workspace_tree_erasure_done d WHERE NOT (d.host_key = ANY (p_roster))
          UNION SELECT h.host_key FROM public.workspace_tree_erasure_hosts h WHERE NOT (h.host_key = ANY (p_roster)) AND h.last_seen_at > now() - interval '24 hours') x;

  -- CTO D4 / R2-2: a host this roster does not know, seen in the last 24 hours, means this roster is stale.
  IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_hosts h WHERE NOT (h.host_key = ANY (p_roster)) AND h.last_seen_at > now() - interval '24 hours') THEN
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
  'host outside the roster seen < 24 h ago (workspace_tree_erasure_hosts), finalizes nothing. Returns the count '
  'and the outside host keys. Never deletes a host row. A valid roster first marks retained (workspace_has_members) '
  'every non-retained request whose owner rows are gone while a workspace_members row exists.';

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_owner_gone(workspace). Same signature as 195. TRUE only when no auth.users / public.users
-- row holds the id (checked first) AND no workspace_members row keys on it (R2-1). 195 trusted a request row as
-- provenance even with a member row left; since 196 a member present at deletion yields a RETAINED row, so a
-- member present now on a non-retained row can only have joined after account-delete read the membership, and
-- that member's working tree must not be reaped. With the shortcut gone, the request row no longer matters.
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
  RETURN NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = p_workspace_id);
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_owner_gone(uuid) IS
  '#13364 / PR #13387: service-role proof that an account is gone: no auth.users / public.users row (checked '
  'first) and no workspace_members row for the workspace. No request row is trusted as provenance.';

-- ---------------------------------------------------------------------------
-- workspace_tree_erasure_open_ages(roster, limit). Same signature as 195. Non-retained requests only. Up to p_limit
-- owner-gone requests (oldest first) AND up to p_limit owner-present ones (oldest first), owner-gone listed first:
-- two separate windows, so neither class can push the other out (the 20d/28d escalation reads the first, the 24 h
-- request-stale-owner warning the second). owner_gone is computed inline (the same anti-joins as list_open,
-- workspace_members included). No workspace id. The CTE columns are x_-prefixed: an unqualified name equal to an
-- OUT column would be ambiguous in plpgsql.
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
  WITH base AS (
    SELECT r.requested_at AS x_requested_at,
           r.workspace_id AS x_workspace_id,
           (NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id) AND NOT EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id) AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id)) AS x_gone
      FROM public.workspace_tree_erasure_requests r
     WHERE r.retained_reason IS NULL
  ), w AS (
    (SELECT * FROM base WHERE base.x_gone ORDER BY base.x_requested_at, base.x_workspace_id LIMIT p_limit)
    UNION ALL
    (SELECT * FROM base WHERE NOT base.x_gone ORDER BY base.x_requested_at, base.x_workspace_id LIMIT p_limit)
  )
  SELECT GREATEST(0, floor(extract(epoch FROM (now() - w.x_requested_at))))::bigint,
         w.x_gone,
         ARRAY(SELECT k FROM unnest(COALESCE(p_roster, ARRAY[]::text[])) k
                WHERE NOT EXISTS (
                        SELECT 1 FROM public.workspace_tree_erasure_done d
                         WHERE d.workspace_id = w.x_workspace_id AND d.host_key = k)
                ORDER BY k)
    FROM w
   ORDER BY w.x_gone DESC, w.x_requested_at, w.x_workspace_id;
END;
$$;

REVOKE ALL ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) TO service_role;

COMMENT ON FUNCTION public.workspace_tree_erasure_open_ages(text[], int) IS
  '#13364 / PR #13387: service-role age reader over non-retained requests: up to p_limit owner-gone and up to '
  'p_limit owner-present rows (two windows, oldest first, owner-gone listed first): age in seconds, whether the '
  'owner is gone, and the roster keys still lacking a done row. No workspace id.';
