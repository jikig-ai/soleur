-- Reverts 195: drop the six RPCs, then the three tables.
-- REFUSES while any request row is open: dropping an open request discards the only durable record of owed
-- Art. 17 erasures on a peer host. REFUSES while the counter holds rows, unless the operator sets
-- app.workspace_tree_erasure_counts_drop_ok = 'on' for the session (the counter is the only record of how
-- long past erasures took; dropping it is a deliberate choice, not a side effect). REFUSES while migration 196
-- is applied (retained_reason exists): revert 196 first, or its functions survive this file.
-- It runs as ONE transaction (BEGIN ... COMMIT): the ACCESS EXCLUSIVE lock taken before the checks is held
-- through the DROPs, so no request can be recorded between the check and the drop. (The migration runner never
-- runs down files; this is applied by hand.)
-- APPLY WITH: psql -v ON_ERROR_STOP=1 -f 195_workspace_tree_erasure_ledger.down.sql
--   (counter override: SET it inside the same session, on the session pooler, never through PGOPTIONS (a pooler
--    may not forward startup options): psql "<url>" -v ON_ERROR_STOP=1
--    -c "SET app.workspace_tree_erasure_counts_drop_ok = on" -f 195_workspace_tree_erasure_ledger.down.sql)
BEGIN;

DO $$
BEGIN
  IF to_regclass('public.workspace_tree_erasure_requests') IS NOT NULL
     AND to_regclass('public.workspace_tree_erasure_done') IS NOT NULL
     AND to_regclass('public.workspace_tree_erasure_counts') IS NOT NULL THEN
    -- Lock first: a request recorded between the check and the drop would otherwise be destroyed.
    LOCK TABLE public.workspace_tree_erasure_requests, public.workspace_tree_erasure_done, public.workspace_tree_erasure_counts IN ACCESS EXCLUSIVE MODE;
    IF EXISTS (SELECT 1 FROM information_schema.columns
                WHERE table_schema = 'public' AND table_name = 'workspace_tree_erasure_requests' AND column_name = 'retained_reason') THEN
      RAISE EXCEPTION '195 down refused: migration 196 is applied (retained_reason exists). Apply 196_workspace_tree_erasure_retained_and_paging.down.sql first.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_requests) THEN
      RAISE EXCEPTION 'Refusing to drop workspace_tree_erasure_requests: it holds open erasure requests. Re-land the code, or clear abandoned deletions (runbook: Blocking requests). Nothing finalizes while it is reverted.';
    END IF;
    IF EXISTS (SELECT 1 FROM public.workspace_tree_erasure_counts) AND COALESCE(current_setting('app.workspace_tree_erasure_counts_drop_ok', true), '') <> 'on' THEN
      RAISE EXCEPTION 'Refusing to drop workspace_tree_erasure_counts: it holds the monthly erasure counts. Export them, then set app.workspace_tree_erasure_counts_drop_ok = on to proceed.';
    END IF;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.workspace_tree_erasure_open_ages(text[], int);
DROP FUNCTION IF EXISTS public.workspace_tree_erasure_owner_gone(uuid);
DROP FUNCTION IF EXISTS public.finalize_workspace_tree_erasure(text[]);
DROP FUNCTION IF EXISTS public.mark_workspace_tree_erasure_done(uuid, text);
DROP FUNCTION IF EXISTS public.list_workspace_tree_erasure_open(text, int);
DROP FUNCTION IF EXISTS public.record_workspace_tree_erasure_request(uuid);
DROP INDEX IF EXISTS public.workspace_tree_erasure_requests_requested_at_idx;
DROP TABLE IF EXISTS public.workspace_tree_erasure_counts;
DROP TABLE IF EXISTS public.workspace_tree_erasure_done;
DROP TABLE IF EXISTS public.workspace_tree_erasure_requests;

COMMIT;
